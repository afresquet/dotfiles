import hashlib
import json
from pathlib import Path
import re
import runpy
import tempfile

from jinja2 import FileSystemLoader
from jinja2.sandbox import ImmutableSandboxedEnvironment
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

electricity = yaml.safe_load(Path("electricity.yaml").read_text())
rate = electricity["input_number"]["electricity_rate"]
assert "initial" not in rate and rate["min"] == 0 and rate["step"] <= 0.001
page = electricity["lovelace"]["dashboards"]["dashboard-energy-costs"]
assert page["filename"] == "energy-costs.yaml"
sections = yaml.safe_load(Path(page["filename"]).read_text())["views"][0]["sections"]
assert sections[0]["cards"][2]["entities"] == ["input_number.electricity_rate"]
summary = prepare["OVERVIEW"]
assert summary in views[0]["header"]["card"]["content"]
with tempfile.TemporaryDirectory() as tmp:
    path = Path(tmp) / ".storage/lovelace.dashboard_house"
    path.parent.mkdir()
    original = {"version": 1, "key": path.name, "data": {"config": {"views": [
        {"path": "home", "header": {"card": {"type": "markdown", "content": "My edits"}}},
        {"path": "other", "sections": []},
    ]}}}
    path.write_text(json.dumps(original))
    prepare["add_energy_summary"](Path(tmp))
    updated = json.loads(path.read_text())
    assert json.loads(path.with_name(path.name + ".before_energy").read_text()) == original
    assert updated["data"]["config"]["views"][0]["header"]["card"]["content"] == "My edits\n\n" + summary + "\n"
    assert updated["data"]["config"]["views"][1] == original["data"]["config"]["views"][1]
    path.write_text(json.dumps(original))
    prepare["add_energy_summary"](Path(tmp))
    assert json.loads(path.read_text()) == original

env = ImmutableSandboxedEnvironment(loader=FileSystemLoader("."))
values, units = {}, {}


def state_attr(entity, attr):
    if attr == "unit_of_measurement":
        return units.get(entity)
    if attr == "last_period" and entity == "sensor.appliance_daily":
        return "250"


env.globals.update(states=values.get, state_attr=state_attr)
meters = env.get_template("energy.jinja").module.meters
assert len(meters) >= 3
for period in ("today", "yesterday", "month"):
    assert len({m.get(period, m["today"]) for m in meters}) == len(meters)

# Isolate the three original loads, then simulate adding a native meter.
del meters[3:]
for section, period in zip(sections, ["today", "yesterday", "month"], strict=True):
    ids = ["input_number.electricity_rate"] + [
        f"sensor.{plug}_energy_{period}" for plug in ("washing_machine", "christmas_tree", "living_room")
    ]
    assert [meter[period] for meter in meters] == ids[1:]
    template = env.from_string(section["cards"][1]["content"])
    values.update(zip(ids, ["0.25", "1.5", "0.02", "0"]))
    units.update(dict.fromkeys(ids[1:], "kWh"))

    def render():
        rows = template.render().strip().splitlines()
        assert len(rows) == len(meters) + 3 and all(row.startswith("|") for row in rows)
        return rows

    assert render()[2:] == [
        "| Washer | 1.500 | €0.375 |",
        "| Christmas tree | 0.020 | €0.005 |",
        "| Living room | 0.000 | €0.000 |",
        "| **Total** | **1.520** | **€0.380** |",
    ]
    values[ids[0]] = "0.50"
    assert "€0.760" in render()[-1]
    for missing in ("unknown", "unavailable", "0"):
        values[ids[0]] = missing
        assert "€" not in "".join(render())
    values[ids[0]] = "0.25"
    values[ids[3]] = "unknown"
    assert render()[-1] == "| **Total (2/3)** | **1.520** | **€0.380** |"
    values[ids[1]] = "unavailable"
    assert render()[2] == "| Washer | — | — |"
    assert render()[-1] == "| **Total (1/3)** | **0.020** | **€0.005** |"
    values[ids[2]] = "unknown"
    assert render()[-1] == "| **Total (0/3)** | **—** | **—** |"
    values[ids[3]] = "0"
    assert render()[-1] == "| **Total (1/3)** | **0.000** | **€0.000** |"
    values[ids[1]] = "1.5"
    meters.append({"name": "Appliance", "today": "sensor.appliance_daily", "month": "sensor.appliance_month"})
    values.update({"sensor.appliance_daily": "500", "sensor.appliance_month": "0.001"})
    units.update({"sensor.appliance_daily": "Wh", "sensor.appliance_month": "MWh"})
    expected = {"today": "0.500", "yesterday": "0.250", "month": "1.000"}
    assert f"| Appliance | {expected[period]} |" in render()[-2]
    units[ids[1]] = "W"
    assert "Total (2/4)" in render()[-1]
    units[ids[1]] = "kWh"
    meters.pop()

values["sensor.washing_machine_energy_month"] = "8"
overview = env.from_string(summary).render()
assert "Today** 1.500 kWh · €0.375 (2/3)" in overview
assert "This month** 8.000 kWh · €2.000 (2/3)" in overview
