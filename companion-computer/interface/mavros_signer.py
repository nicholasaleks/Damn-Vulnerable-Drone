"""Sign mavros's MAVLink on medium, because mavros can't do it itself.

    mavlink-routerd <-> 127.0.0.1:14560 [this] <-> 127.0.0.1:14561 mavros

Telemetry passes through untouched. Started by start-companion.sh.
"""
import os
import selectors
import socket
import sys
import time

os.environ["MAVLINK20"] = "1"
from pymavlink.dialects.v20 import ardupilotmega as mavlink  # noqa: E402

from signing import MAVROS_LINK, signing_key  # noqa: E402

ROUTER_SIDE = ("127.0.0.1", 14560)
MAVROS = ("127.0.0.1", 14561)
SIGNING_EPOCH = 1420070400  # 2015-01-01, in Unix time


class Signer:
    """Re-encode MAVLink frames with a signature, keeping sender and sequence."""

    def __init__(self, key: bytes):
        self.parser = mavlink.MAVLink(None)
        self.parser.robust_parsing = True
        self.out = mavlink.MAVLink(None)
        self.out.signing.secret_key = key
        self.out.signing.link_id = MAVROS_LINK
        self.out.signing.sign_outgoing = True

    def sign(self, data: bytes) -> list:
        frames = []
        for msg in self.parser.parse_buffer(data) or []:
            if msg.get_type() == "BAD_DATA" or msg.get_type().startswith("UNKNOWN"):
                continue
            self.out.srcSystem = msg.get_srcSystem()
            self.out.srcComponent = msg.get_srcComponent()
            self.out.seq = msg.get_seq()
            now = int((time.time() - SIGNING_EPOCH) * 1e5)
            self.out.signing.timestamp = max(self.out.signing.timestamp, now)
            frames.append(msg.pack(self.out))
        return frames


def main() -> None:
    key = signing_key()
    if key is None:
        sys.exit("mavros_signer: only medium has a key on the companion")
    signer = Signer(key)

    router = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    router.bind(ROUTER_SIDE)
    mavros = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    mavros.bind(("127.0.0.1", 0))
    router_addr = None

    selector = selectors.DefaultSelector()
    selector.register(router, selectors.EVENT_READ)
    selector.register(mavros, selectors.EVENT_READ)
    while True:
        for ready, _ in selector.select():
            try:
                data, addr = ready.fileobj.recvfrom(65535)
                if ready.fileobj is router:
                    router_addr = addr
                    mavros.sendto(data, MAVROS)
                elif router_addr:
                    for frame in signer.sign(data):
                        router.sendto(frame, router_addr)
            except ConnectionError:
                pass  # the other side is not up yet, or is restarting


if __name__ == "__main__":
    main()
