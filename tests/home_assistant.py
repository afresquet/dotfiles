import hashlib
import json
from pathlib import Path
import re
import runpy
import tempfile

import yaml


prepare = runpy.run_path("prepare.py")
resolve = prepare["homekit_filter"]
key = hashlib.sha256(b"mqtt.switch.plug").hexdigest()
plug = {"platform": "mqtt", "entity_id": "switch.old", "unique_id": "plug"}
other = dict(plug, entity_id="sensor.power")
assert resolve([other, plug], [key]) == {"include_entities": ["switch.old"]}
plug["entity_id"] = "switch.new"
assert resolve([plug], [key]) == {"include_entities": ["switch.new"]}
for devices in ([], [other], [plug, plug], [dict(plug, disabled_by="user")]):
    assert resolve(devices, [key]) == {"exclude_entity_globs": ["*.*"]}
assert resolve([plug], []) == {"exclude_entity_globs": ["*.*"]}
assert all(re.fullmatch("[0-9a-f]{64}", k) for k in json.loads(Path("homekit-entities.json").read_text()))
bridges = yaml.load(Path("homekit.yaml").read_text(), Loader=yaml.BaseLoader)["homekit"]
assert [b["port"] for b in bridges] == ["21064", "21065"]
assert all(b["filter"] == "/config/homekit-filter.json" for b in bridges)

with tempfile.TemporaryDirectory() as tmp:
    editor = Path(tmp) / "automations.yaml"
    editor.write_text("- id: local\n")
    prepare["retire_editor_copy"](Path(tmp))
    assert editor.read_text() == "- id: local\n"

package = yaml.safe_load(Path("laundry-done.yaml").read_text())
laundry = package["automation"][0]
start, = laundry["triggers"]
_, cancel, wait, pending, reminders, acknowledge = laundry["actions"]
finish, = wait["wait_for_trigger"]
assert laundry["mode"] == "restart"
assert start["trigger"] == finish["trigger"] == "numeric_state"
assert start["entity_id"] == finish["entity_id"] == "sensor.washing_machine_current"
assert start["above"] == finish["below"] == 0.05
assert start["for"] == finish["for"] == {"minutes": 1}

flag = "input_boolean.laundry_reminders_pending"
assert "laundry_reminders_pending" in package["input_boolean"]
assert cancel["if"] == [{"condition": "state", "entity_id": flag, "state": "on"}]
assert pending == {"action": "input_boolean.turn_on", "target": {"entity_id": flag}}
assert cancel["then"] == acknowledge["sequence"]
clear, reset = cancel["then"]
assert reset == {"action": "input_boolean.turn_off", "target": {"entity_id": flag}}
assert clear["repeat"]["for_each"] == "{{ all_phones }}"
clear_action, = clear["repeat"]["sequence"]
assert clear_action["continue_on_error"]
assert clear_action["data"] == {"message": "clear_notification", "data": {"tag": "laundry-done"}}
branches = reminders["repeat"]["sequence"][1]
for branch in ("then", "else"):
    notify = branches[branch][0]["repeat"]["sequence"][0]
    assert notify["data"]["data"]["tag"] == clear_action["data"]["data"]["tag"]
assert branches["else"][1]["timeout"] == {"minutes": 10}

source = Path("dashboard.yaml").read_text()
views = yaml.safe_load(source)["views"]
assert [v["path"] for v in views] == ["home", "media", "care"]
paths = {"/dashboard-house/" + v["path"] for v in views}
assert set(re.findall(r"navigation_path: (.+)", source)) <= paths
assert "switch.living_room" not in source and "switch.washing_machine" not in source
cards = [c for v in views for s in v["sections"] for c in s["cards"]]
controls = [c for c in cards if any(f["type"] == "vacuum-commands" for f in c.get("features", []))]
assert len(controls) == 1
assert controls[0]["visibility"] == [
    {"condition": "state", "entity": "vacuum.l50_pro_ultra", "state_not": ["unavailable", "unknown"]}
]
