#!/bin/bash
set -Eeuo pipefail

# Always run from this script's directory
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

# Stable Compose project name (defaults to folder name)
export COMPOSE_PROJECT_NAME="damn-vulnerable-drone"

# Allow ground-control-station QGC app GUI
xhost +local:docker >/dev/null 2>&1 || true

# Colors
CYAN='\033[0;36m'
RED='\033[0;31m'
NC='\033[0m'

print_banner() {
  [[ -f "$SCRIPT_DIR/banner.txt" ]] && cat "$SCRIPT_DIR/banner.txt"
}

print_text_banner() {
  [[ -f "$SCRIPT_DIR/banner.txt" ]] && tail -n 5 "$SCRIPT_DIR/banner.txt"
}

show_help() {
  print_banner
  cat <<EOF
Usage: sudo $0 [OPTIONS]

Start the Damn Vulnerable Drone simulator.

Options:
  --mode [full|lite]     Choose simulator mode:
                           - full: 3D environment (GPU + drivers required)
                           - lite: no GPU, minimal requirements
  --difficulty [easy|medium|hard]
                         Choose how well the drone is defended (default: medium):
                           - easy:   open Wi-Fi, no companion computer login,
                                     unsigned MAVLink
                           - medium: WEP Wi-Fi, weak companion computer password,
                                     MAVLink signed with a weak key
                           - hard:   WPA2 Wi-Fi, random companion computer password,
                                     MAVLink signed with a random key
                         Also starts the matching Wi-Fi network, unless
                         --wifi or --no-wifi is given
  --wifi [open|wep|wpa2] Start with virtual drone Wi-Fi network
  --no-wifi              Start without virtual Wi-Fi (instant access)
  -h, --help             Show this help and exit
EOF
}

# --- Root check ---
if [[ "$EUID" -ne 0 ]]; then
  echo "This script must be run with sudo privileges."
  echo "Please run it again with 'sudo ./start.sh'"
  exit 1
fi

# --- Args ---
wifi_simulation=""
wifi_mode=""
sim_mode=""
difficulty=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --mode)
      sim_mode="${2:-}"
      if [[ -z "${sim_mode}" || ! "${sim_mode}" =~ ^(lite|full)$ ]]; then
        echo "Error: --mode must be 'lite' or 'full'"; exit 1
      fi
      shift 2
      ;;
    --difficulty)
      difficulty="${2:-}"
      if [[ ! "$difficulty" =~ ^(easy|medium|hard)$ ]]; then
        echo "Error: --difficulty must be 'easy', 'medium' or 'hard'"; exit 1
      fi
      shift 2
      ;;
    --wifi)
      wifi_simulation="y"
      wifi_mode="${2:-}"
      if [[ -z "$wifi_mode" || ! "$wifi_mode" =~ ^(open|wep|wpa2)$ ]]; then
        echo "Error: --wifi requires 'open', 'wep' or 'wpa2'"; exit 1
      fi
      shift 2
      ;;
    --no-wifi)
      wifi_simulation="n"
      shift
      ;;
    -h|--help)
      show_help; exit 0
      ;;
    *)
      echo "Unknown option: $1"; show_help; exit 1
      ;;
  esac
done

# --- Helpers ---
# Returns 1 if GPU is Ok, returns 0 if GPU fails
gpu_ok() {
  command -v nvidia-smi >/dev/null 2>&1 || return 0
  docker info --format '{{json .Runtimes}}' 2>/dev/null | grep -q '"nvidia"' || return 0
  return 1
}

check_virtual_interface() {
  local interface="$1"
  local phy_device
  phy_device=$(readlink -f "/sys/class/net/$interface/device/ieee80211" 2>/dev/null || true)
  if [[ -n "$phy_device" && "$phy_device" =~ "mac80211_hwsim" ]]; then
    return 1
  else
    return 0
  fi
}

# Send drone telemetry to the GCS over the simulated Wi-Fi.
# The companion app picks its MAVLink destinations once, at boot, which is
# before this script assigns the Wi-Fi addresses. It therefore falls back to the
# GCS's Docker address and nothing is visible on the air. Correct that here,
# before Stage 1 launches mavlink-routerd with the stored destinations.
route_telemetry_over_wifi() {
  local companion_cid="$1"
  docker exec -i "$companion_cid" python3 - <<'PY'
import json, sys, time, urllib.request

API = "http://127.0.0.1:3000/telemetry"
DOCKER_GCS = {"ip": "10.13.0.4", "port": 14550}
WIFI_GCS = {"ip": "192.168.13.14", "port": 14550}

def call(path, body=None):
    data = None if body is None else json.dumps(body).encode()
    req = urllib.request.Request(f"{API}/{path}", data, {"Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=5) as resp:
        return json.load(resp)

# The app seeds its destinations before it starts serving, so once this
# answers the list is final.
deadline = time.time() + 90
while True:
    try:
        current = call("udp-destinations")
        break
    except OSError as err:
        if time.time() > deadline:
            sys.exit(f"companion web app not reachable: {err}")
        time.sleep(2)

if WIFI_GCS not in current:
    call("add-udp-destination", WIFI_GCS)
if DOCKER_GCS in current:
    call("remove-udp-destination", DOCKER_GCS)
PY
}

first_virtual_card() {
  local int
  while read -r int; do
    if ! check_virtual_interface "$int"; then
      echo "$int"; return
    fi
  done < <(iw dev | awk '$1=="Interface"{print $2}' | tac)
}

increment_interface_number() {
  local interface="$1"
  local number; number=$(echo "$interface" | grep -o '[0-9]*$')
  local prefix; prefix=$(echo "$interface" | sed 's/[0-9]*$//')
  echo "${prefix}$((number + 1))"
}

stop_all_stacks() {
  echo "[+] Stopping any previous stacks..."
  docker compose -f "$SCRIPT_DIR/docker-compose.yaml" down --remove-orphans -v || true
  docker compose -f "$SCRIPT_DIR/docker-compose-lite.yaml" down --remove-orphans -v || true

  # Extra safety: remove leftovers from runs under another project name
  # (older checkouts, or `docker compose up` before the compose files pinned
  # it). Container names are fixed, so any leftover blocks a new start.
  local names=(
    flight-controller flight-controller-lite
    companion-computer companion-computer-lite
    ground-control-station ground-control-station-lite
    simulator simulator-lite
  )
  for n in "${names[@]}"; do
    docker rm -f "$n" >/dev/null 2>&1 || true
  done
  docker network rm simulator >/dev/null 2>&1 || true
}

clean_up_and_setup() {
  echo -e "${CYAN}[+] Running system clean up...${NC}"
  stop_all_stacks

  # Delete virtual wireless interfaces
  while read -r iface; do
    if ! check_virtual_interface "$iface"; then
      echo "Removing $iface..."
      iw dev "$iface" del >/dev/null 2>&1 || true
    fi
  done < <(iw dev | awk '$1=="Interface"{print $2}' | tac)

  modprobe -r mac80211_hwsim 2>/dev/null || true
  service networking start >/dev/null 2>&1 || true
  service NetworkManager start >/dev/null 2>&1 || true
  echo -e "${CYAN}[+] System ready...${NC}"
}

# --- Start ---
print_banner
clean_up_and_setup

# OS detection (only used for interactive Wi-Fi question)
OS_ID=$(grep ^ID= /etc/os-release 2>/dev/null | cut -d= -f2 | tr -d '"')

# Ask for mode if not provided
if [[ -z "${sim_mode}" ]]; then
  echo "Select simulator mode:"
  echo "  [1] Lite (no GPU, minimal requirements)"
  echo "  [2] Full (3D, GPU required)"
  read -rp "Enter 1 or 2 [default: 1]: " choice
  case "${choice:-1}" in
    2) sim_mode="full" ;;
    *) sim_mode="lite" ;;
  esac
fi

# FULL mode GPU check

if [[ "${sim_mode}" == "full" ]] && ! gpu_ok; then
  echo "GPU runtime not detected (need NVIDIA drivers + nvidia-container-runtime)."
  read -rp "Fall back to Lite mode? [Y/n]: " fb
  fb="${fb:-Y}"
  if [[ "$fb" =~ ^[Yy]$ ]]; then
    sim_mode="lite"
    echo "Switching to Lite mode."
  else
    echo "Continuing in Full mode without GPU (may fail or be slow)."
  fi
fi

# Select compose file & service names
if [[ "${sim_mode}" == "lite" ]]; then
  DOCKER_COMPOSE_FILE="$SCRIPT_DIR/docker-compose-lite.yaml"
  CC_SVC="companion-computer-lite"
  GCS_SVC="ground-control-station-lite"
  SIM_SVC="simulator-lite"
else
  DOCKER_COMPOSE_FILE="$SCRIPT_DIR/docker-compose.yaml"
  CC_SVC="companion-computer"
  GCS_SVC="ground-control-station"
  SIM_SVC="simulator"
fi

# Compose wrapper (for the selected file)
compose() { docker compose -f "$DOCKER_COMPOSE_FILE" "$@"; }

# The launch sections below pipe through `tee dvd.log`, so Compose thinks it
# is not on a terminal and drops its per-container colors. Keep them when
# start.sh itself is running on a terminal.
LOG_ANSI=()
[[ -t 1 ]] && LOG_ANSI=(--ansi always)

# Download any missing images before the logged section below. Run here,
# straight on the terminal, Docker draws one live progress bar per image;
# inside the `| tee` block it isn't a TTY, so Docker falls back to printing a
# line for every layer event ("Downloading 41.94MB", "Extracting 9B", ...).
# Images already present (pulled or built locally) are left untouched.
pull_missing_images() {
  local img missing=0
  while read -r img; do
    [[ -n "$img" ]] || continue
    docker image inspect "$img" >/dev/null 2>&1 || missing=$((missing + 1))
  done < <(compose config --images 2>/dev/null)
  if (( missing == 0 )); then
    echo -e "${CYAN}[+] Docker images already present.${NC}"
    return 0
  fi
  echo -e "${CYAN}[+] Downloading ${missing} Docker image(s); first run only, this can take a while...${NC}"
  local args=()
  compose pull --help 2>/dev/null | grep -q -- '--policy' && args+=(--policy missing)
  [[ -t 1 ]] || args+=(--quiet)
  if ! compose pull ${args[@]+"${args[@]}"}; then
    echo -e "${RED}[!] Image download failed; Docker Compose will try to build them locally instead.${NC}"
  fi
}

# Read by docker compose
export DIFFICULTY="${difficulty:-medium}"
case "$DIFFICULTY" in
  easy)   difficulty_wifi="open" ;;
  medium) difficulty_wifi="wep" ;;
  hard)   difficulty_wifi="wpa2" ;;
esac

# --difficulty also picks the Wi-Fi, unless --wifi/--no-wifi already did
if [[ -n "$difficulty" && -z "$wifi_simulation" ]]; then
  if modinfo mac80211_hwsim >/dev/null 2>&1; then
    wifi_simulation="y"
    wifi_mode="$difficulty_wifi"
  else
    echo -e "${RED}[!] This system can't simulate Wi-Fi (no mac80211_hwsim); starting without it.${NC}"
    wifi_simulation="n"
  fi
fi

# Ask Wi-Fi if not set via args (only on Kali, to match original behavior)
if [[ -z "$wifi_simulation" ]]; then
  if [[ "$OS_ID" == "kali" ]]; then
    read -rp "Start with virtual drone Wi-Fi network? [y/N]: " wifi_simulation
    if [[ "$wifi_simulation" =~ ^[Yy]$ ]]; then
      wifi_simulation="y"
      read -rp "Wi-Fi mode (open|wep|wpa2) [default: ${difficulty_wifi}]: " wifi_mode
      wifi_mode="${wifi_mode:-$difficulty_wifi}"
      wifi_mode="$(echo "$wifi_mode" | tr '[:upper:]' '[:lower:]')"
      [[ "$wifi_mode" =~ ^(open|wep|wpa2)$ ]] || { echo "Invalid Wi-Fi mode."; exit 1; }
    else
      wifi_simulation="n"
    fi
  else
    echo -e "${RED}Warning: Non-Kali systems not tested for virtual Wi-Fi setup."
    echo -e "${RED}Use 'docker compose -f docker-compose[-lite].yaml up' if needed.${NC}"
    exit 1
  fi
fi

# Version
get_version() {
  local vf="$SCRIPT_DIR/version.txt"
  [[ -f "$vf" ]] && cat "$vf" || echo "Version file not found"
}
version="$(get_version)"

print_difficulty() {
  local source="" wifi="off" login="login required" signing="required"
  [[ -z "$difficulty" ]] && source=" (default)"
  [[ "$wifi_simulation" == "y" ]] && wifi="${wifi_mode^^}"
  case "$DIFFICULTY" in
    easy) login="no login"; signing="off" ;;
    hard) signing="required, random key" ;;
  esac
  echo -e "${CYAN}[+] Difficulty: ${DIFFICULTY^^}${source}"
  echo -e "${CYAN}[+]   Wi-Fi:            ${wifi}"
  echo -e "${CYAN}[+]   Companion web UI: ${login}"
  echo -e "${CYAN}[+]   MAVLink signing:  ${signing}"
  echo -e "${CYAN}[+]   Change it with --difficulty easy|medium|hard${NC}"
}

# --- Launch paths ---
if [[ "$wifi_simulation" == "y" ]]; then
  echo -e "${CYAN}[+] Starting simulation with a virtual Wi-Fi network...${NC}"
  print_difficulty
  pull_missing_images
  LOG_FILE="dvd.log"
  {
    echo -e "${CYAN}[+] Starting Docker Lab Environment - $(date)${NC}"

    # Build/pull Docker images BEFORE touching the host wireless stack.
    # airmon-ng below kills NetworkManager/wpa_supplicant/dhclient, which
    # breaks DNS and any in-flight image pulls.
    stop_all_stacks
    echo -e "${CYAN}[+] Starting Docker Compose (mode: ${sim_mode})...${NC}"
    compose up -d --quiet-pull

    # Container IDs via compose (robust even without container_name)
    CC_CID="$(compose ps -q "$CC_SVC" || true)"
    GCS_CID="$(compose ps -q "$GCS_SVC" || true)"
    [[ -n "$CC_CID" && -n "$GCS_CID" ]] || { echo "Containers not up yet."; }

    # Readiness
    MAX_RETRIES=100; RETRY_INTERVAL=10; RETRY_COUNT=0
    while [[ $RETRY_COUNT -lt $MAX_RETRIES ]]; do
      echo -e "${CYAN}[+] Checking containers ready (attempt $((RETRY_COUNT+1))/$MAX_RETRIES)...${NC}"
      if compose ps | grep -q "$CC_SVC" && compose ps | grep -q "$GCS_SVC"; then
        echo -e "${CYAN}[+] Docker containers are ready.${NC}"; break
      fi
      ((RETRY_COUNT++)); sleep "$RETRY_INTERVAL"
    done
    [[ $RETRY_COUNT -eq $MAX_RETRIES ]] && { echo -e "${RED}Containers not ready in time.${NC}"; exit 1; }

    echo -e "${CYAN}[+] Loading kernel modules...${NC}"
    modprobe mac80211_hwsim radios=4

    first_virtual_card_name="$(first_virtual_card || true)"
    echo "First virtual card: ${first_virtual_card_name:-<none>}"
    if [[ -z "$first_virtual_card_name" ]]; then
      echo "Error: No virtual card found. Is 'mac80211_hwsim' available?"
      exit 1
    fi

    # Put first card in monitor mode & kill interfering PIDs
    output="$(airmon-ng start "$first_virtual_card_name" 2>&1 || true)"
    while read -r pid; do
      echo "Killing process $pid"; kill "$pid" || true
    done < <(echo "$output" | grep -oP '^\s*\K[0-9]+(?=\s+\S)')

    DOCKER_BRIDGE_IP="$(ip -4 addr show docker0 | grep -Po 'inet \K[\d.]+' || true)"
    echo -e "${CYAN}[+] Docker bridge IP: ${DOCKER_BRIDGE_IP:-unknown}${NC}"

    echo -e "${CYAN}[+] Moving interfaces to Docker containers...${NC}"
    companion_computer_interface="$(increment_interface_number "$first_virtual_card_name")"
    gcs_interface="$(increment_interface_number "$companion_computer_interface")"
    kali_interface="$(increment_interface_number "$gcs_interface")"

    # Get PIDs using container IDs
    CC_PID="$(docker inspect --format '{{ .State.Pid }}' "$CC_CID")"
    GCS_PID="$(docker inspect --format '{{ .State.Pid }}' "$GCS_CID")"

    CC_PHY_INTERFACE="$(iw dev | awk '/phy#/{phy=$0} /Interface '"$companion_computer_interface"'/{print phy; exit}' | awk -F'#' '{print "phy"$2}')"
    GCS_PHY_INTERFACE="$(iw dev | awk '/phy#/{phy=$0} /Interface '"$gcs_interface"'/{print phy; exit}' | awk -F'#' '{print "phy"$2}')"

    iw phy "$CC_PHY_INTERFACE" set netns "$CC_PID"
    iw phy "$GCS_PHY_INTERFACE" set netns "$GCS_PID"

    echo -e "${CYAN}[+] Setting up Access Point on Companion Computer...${NC}"
    if [[ "$wifi_mode" == "wpa2" || "$wifi_mode" == "open" ]]; then
      export WIFI_MODE="$wifi_mode"
      docker cp "$SCRIPT_DIR/companion-computer/conf/hostapd_${wifi_mode}.conf" "$CC_CID":/etc/hostapd.conf
      docker cp "$SCRIPT_DIR/ground-control-station/conf/wpa_supplicant_${wifi_mode}.conf" "$GCS_CID":/etc/wpa_supplicant/wpa_supplicant.conf
    elif [[ "$wifi_mode" == "wep" ]]; then
      unset WIFI_MODE
      docker cp "$SCRIPT_DIR/companion-computer/conf/hostapd_wep.conf" "$CC_CID":/etc/hostapd.conf
    else
      echo "[!] Invalid Wi-Fi mode: $wifi_mode"; exit 1
    fi

    docker exec "$CC_CID" sh -c '
      ip a a 192.168.13.1/24 dev '"$companion_computer_interface"' &&
      sed -i "s/wlan1/'"$companion_computer_interface"'/" /etc/dnsmasq.conf &&
      sed -i "s/wlan1/'"$companion_computer_interface"'/" /etc/hostapd.conf &&
      : > /var/lib/dhcp/dhcpd.leases &&
      chmod 644 /var/lib/dhcp/dhcpd.leases &&
      nohup hostapd /etc/hostapd.conf > /var/log/hostapd.log 2>&1 & sleep 5 &&
      rm -f /var/run/dhcpd.pid &&
      service isc-dhcp-server start &&
      service dnsmasq start &&
      service isc-dhcp-server stop &&
      service dnsmasq stop &&
      dhcpd -d &
    '

    service NetworkManager start >/dev/null 2>&1 || true

    echo -e "${CYAN}[+] Setting up Ground Control Station Wi-Fi client...${NC}"
    docker exec "$GCS_CID" sh -c "
      pkill -x wpa_supplicant 2>/dev/null || true;
      wpa_supplicant -B -i '$gcs_interface' -c /etc/wpa_supplicant/wpa_supplicant.conf -D nl80211 || true;
      ip addr replace 192.168.13.14/24 dev '$gcs_interface';
      ip route replace 192.168.13.0/24 dev '$gcs_interface';
    " || true

    echo -e "${CYAN}[+] Routing drone telemetry over Wi-Fi...${NC}"
    route_telemetry_over_wifi "$CC_CID" ||
      echo -e "${RED}[!] Could not switch telemetry to Wi-Fi; MAVLink will use the Docker network instead.${NC}"

    echo -e "${CYAN}"
    print_text_banner
    echo -e "${NC}"
    echo -e "${CYAN}------------------------------------------------------"
    echo -e "${CYAN}[+] Build Complete."
    echo -e "${CYAN}[+] Version: ${version}"
    echo -e "${CYAN}[+] Mode: ${sim_mode^^}"
    print_difficulty
    echo -e "${CYAN}------------------------------------------------------"
    echo -e "${CYAN}[+] - Virtual interface ${first_virtual_card_name}mon put into monitoring mode."
    echo -e "${CYAN}[+] - Virtual interface ${kali_interface} is available for regular wifi networking."
    echo -e "${CYAN}------------------------------------------------------"
    echo -e "${CYAN}[+] Damn Vulnerable Drone Lab Environment is running..."
    echo -e "${CYAN}[+] Log file: dvd.log"
    echo -e "${CYAN}[+] Simulator: http://localhost:8000"
    echo -e "${CYAN}------------------------------------------------------${NC}"

    echo -e "${CYAN}[+] Fetching Docker Compose logs...${NC}"
    compose ${LOG_ANSI[@]+"${LOG_ANSI[@]}"} logs -f "$SIM_SVC" "$CC_SVC" "$GCS_SVC"
  } 2>&1 | tee -a "$LOG_FILE"

elif [[ "$wifi_simulation" == "n" ]]; then
  echo -e "${CYAN}[+] Starting simulation without virtual Wi-Fi...${NC}"
  print_difficulty
  pull_missing_images
  LOG_FILE="dvd.log"
  {
    stop_all_stacks
    echo -e "${CYAN}[+] Starting Docker Compose (mode: ${sim_mode})...${NC}"
    compose up -d --quiet-pull

    echo -e "${CYAN}"
    print_text_banner
    echo -e "${NC}"
    echo -e "${CYAN}------------------------------------------------------"
    echo -e "${CYAN}[+] Build Complete."
    echo -e "${CYAN}[+] Version: ${version}"
    echo -e "${CYAN}[+] Mode: ${sim_mode^^}"
    print_difficulty
    echo -e "${CYAN}------------------------------------------------------"
    echo -e "${CYAN}[+] Damn Vulnerable Drone Lab Environment is running..."
    echo -e "${CYAN}[+] Log file: dvd.log"
    echo -e "${CYAN}[+] Simulator: http://localhost:8000"
    echo -e "${CYAN}------------------------------------------------------${NC}"

    echo -e "${CYAN}[+] Fetching Docker Compose logs...${NC}"
    compose ${LOG_ANSI[@]+"${LOG_ANSI[@]}"} logs -f "$SIM_SVC" "$CC_SVC" "$GCS_SVC"
  } 2>&1 | tee -a "$LOG_FILE"
else
  echo "Invalid input for Wi-Fi selection."
  exit 1
fi
