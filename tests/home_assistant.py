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
change, startup, reload_event = laundry["triggers"]
recover, people, active, idle, eligible, pending, finished, reminders, acknowledge = laundry["actions"]
assert laundry["mode"] == "restart"
sensor, = package["template"][0]["binary_sensor"]
assert change["entity_id"] == "binary_sensor." + sensor["name"].lower().replace(" ", "_")
assert change["trigger"] == "state" and change["to"] == ["on", "off"]
assert startup == {"trigger": "homeassistant", "event": "start", "id": "recover"}
assert reload_event == {"trigger": "event", "event_type": "automation_reloaded", "id": "recover"}
assert recover == {"if": "{{ trigger.id == 'recover' }}", "then": [{"delay": {"minutes": 1}}]}
assert change["for"] == {"minutes": 1}
on, = active["if"]
assert on == {"condition": "state", "entity_id": change["entity_id"], "state": "on", "for": change["for"]}
assert idle == dict(on, state="off")
started, cancel, stop = active["then"]
assert "stop" in stop

running = "input_boolean.laundry_running"
flag = "input_boolean.laundry_reminders_pending"
for helper in (running, flag):
    assert "initial" not in package["input_boolean"][helper.split(".")[1]]
assert started == {"action": "input_boolean.turn_on", "target": {"entity_id": running}}
assert finished == {"action": "input_boolean.turn_off", "target": {"entity_id": running}}

env = ImmutableSandboxedEnvironment()
current = env.from_string(sensor["state"])
guard = env.from_string(eligible["value_template"])
assert eligible["condition"] == "template"


def reading(value):
    return current.render(states={"sensor.washing_machine_current": value}.__getitem__).strip()


assert all(reading(v) == "True" for v in ("0.06", "0.08", "0.29", "4.99"))
assert all(reading(v) == "False" for v in ("0", "0.04"))
assert all(reading(v) == "None" for v in ("unknown", "unavailable", "0.05"))


def should_remind(was_running, was_pending):
    restored = {running: was_running, flag: was_pending}
    return guard.render(is_state=lambda entity, state: restored[entity] == state).strip() == "True"


# Idle after a restart must notify for a previously active load or resume a
# pending reminder, but never invent a cycle for an idle machine.
assert should_remind("on", "off")
assert should_remind("off", "on")
assert not should_remind("off", "off")
assert not should_remind("unavailable", "unknown")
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
assert set(re.findall(r"navigation_path: (.+)", source)) <= paths | {"/dashboard-energy-costs/electricity"}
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
cost_view, = yaml.safe_load(Path(page["filename"]).read_text())["views"]
sections = cost_view["sections"]
badge, = cost_view["badges"]
assert badge["entity"] == "input_number.electricity_rate" and badge["tap_action"]["action"] == "more-info"
summary = prepare["OVERVIEW"]
assert summary not in source
tiles = views[0]["sections"][0]["cards"][:3]
assert tiles[0]["heading"] == "Energy costs"
sensors = {s["unique_id"]: s for s in electricity["template"][0]["sensor"]}
assert [t["name"] for t in tiles[1:]] == ["Today", "This month"]
for tile in tiles[1:]:
    sensor = sensors[tile["entity"].split(".")[1]]
    assert tile["type"] == "tile" and tile["vertical"]
    assert tile["entity"] == "sensor." + sensor["name"].lower().replace(" ", "_")
    assert tile["tap_action"] == tile["icon_tap_action"] == {
        "action": "navigate", "navigation_path": "/dashboard-energy-costs/electricity"
    }

for old, removed in [(False, False), (True, False), (True, True)]:
    with tempfile.TemporaryDirectory() as tmp:
        path = Path(tmp) / ".storage/lovelace.dashboard_house"
        path.parent.mkdir()
        if old:
            path.with_name(path.name + ".before_energy").touch()
        content = "My edits\n" + ("\n" + summary + "\n" if old and not removed else "")
        original = {"version": 1, "key": path.name, "data": {"config": {"views": [
            {"path": "home", "type": "sections", "sections": [{"cards": [{"type": "clock"}]}],
             "header": {"card": {"type": "markdown", "content": content}}},
            {"path": "other", "sections": []},
        ]}}}
        path.write_text(json.dumps(original))
        prepare["add_energy_summary"](Path(tmp), Path("dashboard.yaml"))
        updated = json.loads(path.read_text())
        if removed:
            assert updated == original
            continue
        assert json.loads(path.with_name(path.name + ".before_energy_tiles").read_text()) == original
        home, other = updated["data"]["config"]["views"]
        assert home["header"]["card"]["content"] == "My edits\n"
        assert home["sections"][0]["cards"] == tiles + [{"type": "clock"}]
        assert other == original["data"]["config"]["views"][1]
        path.write_text(json.dumps(original))
        prepare["add_energy_summary"](Path(tmp), Path("dashboard.yaml"))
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

    tile = section["cards"][0]
    assert tile["type"] == "tile" and tile["entity"] == "sensor.measured_energy_" + period
    total = env.from_string(sensors["measured_energy_" + period]["state"])

    def render():
        html = template.render().strip()
        assert html.count("<tr>") == html.count("</tr>") == len(meters)
        assert html.startswith('<table role="presentation"') and "</table>" in html
        return html

    html = render()
    assert "Washer</b><br>1.500 kWh" in html and "€0.375" in html and "98.7%" in html
    assert "Christmas tree</b><br>0.020 kWh" in html and "€0.005" in html and "1.3%" in html
    assert "Living room</b><br>0.000 kWh" in html and "€0.000" in html
    assert "mdi:circle-slice-8" in html and "mdi:circle-outline" in html
    assert total.render().strip() == "€0.38 · 1.52 kWh"
    values[ids[0]] = "0.50"
    assert "€0.76" in total.render() and "€0.750" in render()
    for missing in ("unknown", "unavailable", "0"):
        values[ids[0]] = missing
        assert "€" not in render() + total.render()
    values[ids[0]] = "0.25"
    values[ids[3]] = "unknown"
    assert "2 of 3 devices reporting" in render() and total.render().strip() == "€0.38 · 1.52 kWh (2/3)"
    values[ids[1]] = "unavailable"
    html = render()
    assert html.index("Christmas tree") < html.index("Washer</b><br>No reading")
    assert "100.0%" in html and "1 of 3 devices reporting" in html
    assert "0.02 kWh (1/3)" in total.render()
    values[ids[2]] = "unknown"
    assert "0 of 3 devices reporting" in render() and total.render().strip() == "No readings"
    values[ids[3]] = "0"
    assert not re.search(r"\d+\.\d%", render()) and total.render().strip() == "€0.00 · 0.00 kWh (1/3)"
    values[ids[1]] = "1.5"
    meters.append({"name": "Appliance", "today": "sensor.appliance_daily", "month": "sensor.appliance_month"})
    values.update({"sensor.appliance_daily": "500", "sensor.appliance_month": "0.001"})
    units.update({"sensor.appliance_daily": "Wh", "sensor.appliance_month": "MWh"})
    expected = {"today": "0.500", "yesterday": "0.250", "month": "1.000"}
    assert f"Appliance</b><br>{expected[period]} kWh" in render()
    units[ids[1]] = "W"
    assert "2 of 4 devices reporting" in render() and "(2/4)" in total.render()
    units[ids[1]] = "kWh"
    meters.pop()

values["sensor.washing_machine_energy_month"] = "8"
today, month = [env.from_string(sensor["state"]) for sensor in (sensors["measured_energy_today"], sensors["measured_energy_month"])]
assert today.render().strip() == "€0.38 · 1.50 kWh (2/3)"
assert month.render().strip() == "€2.00 · 8.00 kWh (2/3)"
values["input_number.electricity_rate"] = "unknown"
assert month.render().strip() == "8.00 kWh (2/3)"
values["sensor.washing_machine_energy_month"] = values["sensor.living_room_energy_month"] = "unknown"
assert month.render().strip() == "No readings"
