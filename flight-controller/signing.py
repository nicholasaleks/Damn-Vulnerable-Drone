#!/usr/bin/env python3
"""Manage the MAVLink signing key stored on the flight controller.

    signing.py clear      forget the stored key (run while SITL is stopped)
    signing.py provision  load a key over SERIAL0, the drone's "USB" port

On medium and hard, Stage 1 puts telemetry on SERIAL1, because ArduPilot always
accepts unsigned MAVLink on SERIAL0. SERIAL0 only talks to 127.0.0.1 in this
container, so a key loaded here never crosses the network.
"""
import hashlib
import os
import struct
import sys
import time

os.environ["MAVLINK20"] = "1"
from pymavlink import mavutil  # noqa: E402

EEPROM = "/ardupilot/eeprom.bin"
KEY_MAGIC = struct.pack("<I", 0x3852FCD1)  # SIGNING_KEY_MAGIC in GCS_Signing.cpp
USB = "udpin:127.0.0.1:14999"              # --serial0 in simulator/mgmt/routes/stages.py
SIGNING_EPOCH = 1420070400                 # 2015-01-01, in Unix time


def clear():
    """Without its magic number ArduPilot ignores the key. Parameters are kept."""
    if not os.path.exists(EEPROM):
        return
    with open(EEPROM, "r+b") as f:
        offset = f.read().find(KEY_MAGIC)
        if offset >= 0:
            f.seek(offset)
            f.write(bytes(len(KEY_MAGIC)))


def provision(passphrase, timeout=90):
    """Load the key and wait until the autopilot signs with it."""
    key = hashlib.sha256(passphrase.encode()).digest()
    usb = mavutil.mavlink_connection(USB)
    usb.setup_signing(key, allow_unsigned_callback=lambda *_: True)
    deadline = time.time() + timeout
    while time.time() < deadline:
        heartbeat = usb.recv_match(type="HEARTBEAT", blocking=True, timeout=1)
        if heartbeat is None:
            continue
        if heartbeat.get_signed():
            return True
        usb.mav.setup_signing_send(
            heartbeat.get_srcSystem(), heartbeat.get_srcComponent(),
            list(key), int((time.time() - SIGNING_EPOCH) * 1e5))
    return False


if __name__ == "__main__":
    action = sys.argv[1] if len(sys.argv) == 2 else ""
    if action == "clear":
        clear()
    elif action == "provision":
        if not provision(os.environ["SIGNING_PASSPHRASE"]):
            sys.exit("the flight controller did not start signing")
    else:
        sys.exit(__doc__)
