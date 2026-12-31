#!/usr/bin/env bash
set -euo pipefail

# Intentionally do NOT default the env var here; let it be blank.
WIFI_MODE="${WIFI_MODE:-}"   # "", "open", "wep", or "wpa2"
CONF_DIR="/etc/wpa_supplicant"
TARGET="${CONF_DIR}/wpa_supplicant.conf"

mkdir -p "$CONF_DIR"

case "$WIFI_MODE" in
  wpa2)
    SRC="${CONF_DIR}/wpa_supplicant_wpa2.conf"
    ;;
  open)
    SRC="${CONF_DIR}/wpa_supplicant_open.conf"
    ;;
  wep|"")
    # If env is blank/unset or explicitly "wep", use WEP
    SRC="${CONF_DIR}/wpa_supplicant_wep.conf"
    ;;
  *)
    echo "[entrypoint] Unknown WIFI_MODE='${WIFI_MODE}', defaulting to WEP"
    SRC="${CONF_DIR}/wpa_supplicant_wep.conf"
    ;;
esac

[ -f "$SRC" ] || { echo "[entrypoint] Missing config: $SRC" >&2; exit 1; }

ln -sf "$SRC" "$TARGET"
echo "[entrypoint] Selected $(basename "$SRC") -> $TARGET (WIFI_MODE='${WIFI_MODE:-<unset>}')"

# MAVLink signing key, used by MAVProxy and the flight stage scripts
DIFFICULTY="${DIFFICULTY:-medium}"
KEY_FILE="/etc/gcs/signing-passphrase"
MAVPROXY_KEYS="/root/.mavproxy/signing.keys"
mkdir -p "$(dirname "$KEY_FILE")" "$(dirname "$MAVPROXY_KEYS")"

case "$DIFFICULTY" in
  easy)
    rm -f "$KEY_FILE" "$MAVPROXY_KEYS"
    echo "[entrypoint] Difficulty: easy"
    ;;
  medium)
    # Weak on purpose: it is in every common wordlist. The companion computer
    # holds the same passphrase (companion-computer/interface/signing.py).
    echo "maverick" > "$KEY_FILE"
    echo "[entrypoint] Difficulty: medium"
    ;;
  hard)
    # Random, made on first boot, and stored only here and on the drone
    [ -s "$KEY_FILE" ] || python3 -c 'import secrets; print(secrets.token_hex(32))' > "$KEY_FILE"
    echo "[entrypoint] Difficulty: hard"
    ;;
  *)
    echo "[entrypoint] DIFFICULTY must be easy, medium or hard, not '${DIFFICULTY}'" >&2
    exit 1
    ;;
esac

if [ "$DIFFICULTY" != "easy" ]; then
  # MAVProxy reads its key from this file, by link name (--master in /init),
  # without printing anything. On its command line, expect would log the key.
  echo "udp:0.0.0.0:14550 $(cat "$KEY_FILE")" > "$MAVPROXY_KEYS"
  chmod 600 "$KEY_FILE" "$MAVPROXY_KEYS"
fi

exec /usr/bin/expect /init