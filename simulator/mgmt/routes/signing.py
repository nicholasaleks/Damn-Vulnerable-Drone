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
    ok, output = _run(get_container("flight-controller"), ["python3", _FC_TOOL, "clear"])
    if not ok:
        current_app.logger.info("[signing] could not clear the stored key: %s", output)
    return ok


def load_key_over_usb() -> bool:
    ok, passphrase = _run(get_container("ground-control-station"), ["cat", _KEY_FILE])
    if ok:
        ok, output = _run(get_container("flight-controller"),
                          ["python3", _FC_TOOL, "provision"],
                          environment={"SIGNING_PASSPHRASE": passphrase})
    else:
        output = "the ground station has no signing key"
    return _report(ok, output)


def send_key_over_telemetry() -> bool:
    ok, output = _run(get_container("ground-control-station"),
                      ["python3", "/opt/gcs/stages/setup-signing.py"])
    return _report(ok, output)


def _report(ok: bool, output: str) -> bool:
    # The app's logger: a plain module logger drops INFO, hiding the good news
    if ok:
        current_app.logger.info("[signing] The drone now only obeys signed MAVLink commands")
    else:
        current_app.logger.error("[signing] MAVLink signing is OFF: %s", output)
    return ok
