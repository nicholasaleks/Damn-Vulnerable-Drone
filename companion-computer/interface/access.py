"""Web UI access rules for each DVD difficulty level.

    easy    no login; every page and API endpoint is open
    medium  login with a weak password (admin / cyberdrone)
    hard    login with a random password, generated on first boot
"""
from __future__ import annotations

import os
import secrets
from pathlib import Path

from flask import Flask, jsonify, request
from flask_login import current_user

LEVELS = ("easy", "medium", "hard")
DEFAULT_LEVEL = "medium"

# For whoever runs the lab: docker exec companion-computer cat <this file>
PASSWORD_FILE = Path("/root/companion-web-password")

# Blueprints whose endpoints need a login outside easy mode.
_PROTECTED = {"telemetry", "logs", "camera", "wifi"}

# Lab plumbing that has no login session: the simulator's flight stage buttons,
# and start.sh (run inside this container) moving telemetry onto the Wi-Fi.
_SIMULATOR = {"10.13.0.5"}
_LOCAL = {"127.0.0.1"}
_INTERNAL_CALLERS = {
    "telemetry.start_telemetry": _SIMULATOR,
    "telemetry.stop_telemetry": _SIMULATOR,
    "telemetry.get_udp_destinations": _LOCAL,
    "telemetry.add_udp_destination": _LOCAL,
    "telemetry.remove_udp_destination": _LOCAL,
}


def get_level() -> str:
    level = os.environ.get("DIFFICULTY", "").strip().lower() or DEFAULT_LEVEL
    if level not in LEVELS:
        raise SystemExit(f"DIFFICULTY must be one of {', '.join(LEVELS)}, not '{level}'")
    return level


def initial_password(level: str) -> str:
    if level != "hard":
        return "cyberdrone"
    password = secrets.token_urlsafe(18)
    PASSWORD_FILE.touch(mode=0o600)
    PASSWORD_FILE.write_text(password + "\n")
    return password


def session_secret(level: str) -> str:
    # The well-known default lets anyone forge an admin session cookie. That is
    # fair game below hard, where it would bypass the random password.
    default = secrets.token_hex(32) if level == "hard" else "supersecretkey"
    return os.environ.get("FLASK_SECRET_KEY") or default


def init_access(app: Flask, level: str) -> None:
    if level == "easy":
        app.config["LOGIN_DISABLED"] = True  # honoured by @login_required
        return

    @app.before_request
    def require_login():
        if request.blueprint not in _PROTECTED or current_user.is_authenticated:
            return None
        if request.remote_addr in _INTERNAL_CALLERS.get(request.endpoint, ()):
            return None
        if request.method == "GET" and "text/html" in request.headers.get("Accept", ""):
            return app.login_manager.unauthorized()  # browsers go to the login page
        return jsonify({"error": "login required"}), 401
