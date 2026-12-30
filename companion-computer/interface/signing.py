"""MAVLink signing on the companion computer.

    easy    the drone does not require signing
    medium  the companion holds the key and signs its own commands and mavros's,
            so taking over the web UI or the ROS 2 network still controls the drone
    hard    the companion has no key: it can read telemetry but not send commands
"""
from __future__ import annotations

import hashlib
from typing import Optional

from access import get_level

# Weak on purpose, and the same as in ground-control-station/entrypoint.sh
MEDIUM_PASSPHRASE = "maverick"

# The autopilot tracks timestamps per link, so each sender needs its own id
WEB_APP_LINK = 20
MAVROS_LINK = 21


def signing_key() -> Optional[bytes]:
    if get_level() != "medium":
        return None
    return hashlib.sha256(MEDIUM_PASSPHRASE.encode()).digest()


def sign_connection(connection) -> None:
    """Make a mavutil connection sign what it sends, if this level has a key."""
    key = signing_key()
    if key:
        connection.setup_signing(key, allow_unsigned_callback=lambda *_: True, link_id=WEB_APP_LINK)
