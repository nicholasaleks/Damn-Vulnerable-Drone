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
MAVPROXY_INIT="/root/.mavinit.scr"
mkdir -p "$(dirname "$KEY_FILE")"

case "$DIFFICULTY" in
  easy)
    rm -f "$KEY_FILE" "$MAVPROXY_INIT"
    echo "[entrypoint] Difficulty: easy (MAVLink is not signed)"
    ;;
  medium)
    # Weak on purpose: it is in every common wordlist. The companion computer
    # holds the same passphrase (companion-computer/interface/signing.py).
    echo "maverick" > "$KEY_FILE"
    echo "[entrypoint] Difficulty: medium (MAVLink is signed)"
    ;;
  hard)
    # Random, made on first boot, and stored only here and on the drone
    [ -s "$KEY_FILE" ] || python3 -c 'import secrets; print(secrets.token_hex(32))' > "$KEY_FILE"
    echo "[entrypoint] Difficulty: hard (MAVLink is signed)"
    ;;
  *)
    echo "[entrypoint] DIFFICULTY must be easy, medium or hard, not '${DIFFICULTY}'" >&2
    exit 1
    ;;
esac

if [ "$DIFFICULTY" != "easy" ]; then
  chmod 600 "$KEY_FILE"
  # Given to MAVProxy in its startup script, not on its command line: expect
  # prints that line to the container log. The leading @ stops MAVProxy echoing.
  echo "@signing key $(cat "$KEY_FILE")" > "$MAVPROXY_INIT"
  chmod 600 "$MAVPROXY_INIT"
fi

exec /usr/bin/expect /init