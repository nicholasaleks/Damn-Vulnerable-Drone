# simulator/mgmt/routes/signing.py
"""Turn on MAVLink signing at Initial Boot.

    easy    off
    medium  the ground station sends its key to the drone over the telemetry
            link, where it can be sniffed
    hard    the key is loaded at the "bench", over the drone's USB port, before
            telemetry starts. It never crosses the drone network.
"""
from flask import current_app

from .utils import get_container

_KEY_FILE = "/etc/gcs/signing-passphrase"
_FC_TOOL = "/ardupilot/mgmt/signing.py"


def _run(container, command, **kwargs):
    code, output = container.exec_run(command, **kwargs)
    return code == 0, (output or b"").decode(errors="ignore").strip()


def clear_drone_key() -> bool:
    """Forget the key from an earlier flight. Run this while SITL is stopped."""
    ok, _ = _run(get_container("flight-controller"), ["python3", _FC_TOOL, "clear"])
    return ok


def load_key_over_usb() -> None:
    ok, output = _run(get_container("ground-control-station"), ["cat", _KEY_FILE])
    if ok:
        ok, output = _run(get_container("flight-controller"),
                          ["python3", _FC_TOOL, "provision"],
                          environment={"SIGNING_PASSPHRASE": output})
    _warn_unless(ok, output)


def send_key_over_telemetry() -> None:
    ok, output = _run(get_container("ground-control-station"),
                      ["python3", "/opt/gcs/stages/setup-signing.py"])
    _warn_unless(ok, output)


def _warn_unless(ok: bool, output: str) -> None:
    # Silent on success: users are meant to discover signing for themselves
    if not ok:
        current_app.logger.error("[signing] MAVLink signing is OFF: %s", output)
