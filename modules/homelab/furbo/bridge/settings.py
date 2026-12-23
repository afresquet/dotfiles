"""Private configuration shared by the standalone bridge and its pairing tool."""

import json
import logging
import re
from pathlib import Path

SECRET = Path("/run/furbo.json")


def credentials():
    value = json.loads(SECRET.read_text())
    for name in ("token", "email", "password"):
        if not isinstance(value.get(name), str) or not value[name].strip():
            raise ValueError(f"Missing {name}")
    if not re.fullmatch("[a-zA-Z0-9]{32,128}", value["token"]):
        raise ValueError("Invalid bridge token")
    return value


def configure(fp, value):
    # The upstream CLI takes the token on argv and logs account/device metadata.
    logging.disable(logging.CRITICAL)
    fp.log = lambda *_: None
    fp._env_file = lambda: {"FURBO_EMAIL": value["email"], "FURBO_PASSWORD": value["password"]}


def camera_id(devices):
    matches = [d for d in devices if d.get("ProductId") == "FB0030"]
    if len(matches) != 1 or matches[0].get("Id") is None:
        raise ValueError("Expected one Furbo 360")
    device = str(matches[0]["Id"])
    if not re.fullmatch("[a-zA-Z0-9_-]+", device):
        raise ValueError("Invalid device ID")
    return device
