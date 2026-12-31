"""MAVLink signing for the flight stage scripts.

entrypoint.sh writes the passphrase on medium and hard. MAVProxy uses the same
one, and both turn it into a key the way MAVProxy does: SHA-256.
"""
import hashlib
import os
from pathlib import Path

os.environ["MAVLINK20"] = "1"  # signing needs MAVLink 2; set before the import
from pymavlink import mavutil  # noqa: E402

PASSPHRASE_FILE = Path("/etc/gcs/signing-passphrase")


def signing_key():
    """Return the 32-byte key, or None on easy, where nothing is signed."""
    if not PASSPHRASE_FILE.exists():
        return None
    return hashlib.sha256(PASSPHRASE_FILE.read_text().strip().encode()).digest()


def connect(connection_string, link_id):
    """Open a MAVLink connection that signs what it sends.

    The autopilot rejects timestamps that go backwards within one
    (link, system, component) stream, so each script needs its own link_id.
    MAVProxy uses 0.
    """
    master = mavutil.mavlink_connection(connection_string)
    key = signing_key()
    if key:
        # Like MAVProxy, still accept telemetry that is not signed
        master.setup_signing(key, allow_unsigned_callback=lambda *_: True, link_id=link_id)
    return master
