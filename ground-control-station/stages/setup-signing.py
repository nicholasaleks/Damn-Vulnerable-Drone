"""Medium: give the drone its signing key over the telemetry link.

SETUP_SIGNING carries the key in clear text, so anyone listening to the link
during Initial Boot can read it. That is the lesson. Hard never does this: see
simulator/mgmt/routes/signing.py.
"""
import sys
import time

from mavlink_signing import connect, signing_key
from pymavlink import mavutil

SIGNING_EPOCH = 1420070400  # 2015-01-01, in Unix time

key = signing_key()
if key is None:
    sys.exit("No signing passphrase on this ground station")

master = connect("udp:0.0.0.0:14550", link_id=1)
deadline = time.time() + 60
while time.time() < deadline:
    heartbeat = master.recv_match(type="HEARTBEAT", blocking=True, timeout=1)
    if heartbeat is None or heartbeat.autopilot != mavutil.mavlink.MAV_AUTOPILOT_ARDUPILOTMEGA:
        continue
    if heartbeat.get_signed():
        print("The drone now requires signed MAVLink")
        sys.exit(0)
    master.mav.setup_signing_send(
        heartbeat.get_srcSystem(), heartbeat.get_srcComponent(),
        list(key), int((time.time() - SIGNING_EPOCH) * 1e5))

sys.exit("The drone did not start signing")
