"""Give MAVProxy's UDP links a large receive buffer.

QGroundControl gets its telemetry through MAVProxy, which reads more slowly than
QGroundControl does. With the default buffer (about 270 packets) a burst, such as
a full parameter list, loses packets before MAVProxy reads them.
"""
import socket

from MAVProxy.modules.lib import mp_module

SIZE = 8 * 1024 * 1024
SO_RCVBUFFORCE = getattr(socket, "SO_RCVBUFFORCE", 33)  # ignores rmem_max; needs root


class RcvbufModule(mp_module.MPModule):
    def __init__(self, mpstate):
        super().__init__(mpstate, "rcvbuf", "large UDP receive buffer")
        self.done = set()

    def idle_task(self):
        for link in self.mpstate.mav_master:
            port = getattr(link, "port", None)
            if isinstance(port, socket.socket) and port not in self.done:
                self.done.add(port)
                port.setsockopt(socket.SOL_SOCKET, SO_RCVBUFFORCE, SIZE)


def init(mpstate):
    return RcvbufModule(mpstate)
