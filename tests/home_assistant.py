from ast import literal_eval
from datetime import datetime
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
change, startup, reload_event, ack = laundry["triggers"]
recover, people, acknowledge, active, idle, eligible, new_load, pending, finished, reminders = laundry["actions"]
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
assert acknowledge["if"] == "{{ trigger.id == 'ack' }}"
assert cancel["then"] == acknowledge["then"][0]["sequence"]
clear, reset = cancel["then"]
assert reset == {"action": "input_boolean.turn_off", "target": {"entity_id": flag}}
assert clear["repeat"]["for_each"] == "{{ all_phones }}"
clear_action, = clear["repeat"]["sequence"]
assert clear_action["continue_on_error"]
assert clear_action["data"] == {"message": "clear_notification", "data": {"tag": "laundry-done"}}
assert ack == {"trigger": "event", "event_type": "mobile_app_notification_action", "id": "ack"}
assert "initial" not in package["input_text"]["laundry_action"]
assert "initial" not in package["input_text"]["laundry_last_reminder"]
timing, send, wait = reminders["repeat"]["sequence"]
notify = send["then"][0]["repeat"]["sequence"][0]
assert notify["continue_on_error"] and notify["data"]["data"]["tag"] == clear_action["data"]["data"]["tag"]
assert notify["data"]["data"]["actions"][0]["action"] == "{{ states('input_text.laundry_action') }}"
night, absent = wait["choose"]
assert night["conditions"] == "{{ quiet }}" and absent["conditions"] == "{{ away }}"
assert night["sequence"][0]["then"] == [{"wait_for_trigger": [{"trigger": "time", "at": "08:00:00"}]}]
assert absent["sequence"][0]["wait_for_trigger"] == wait["default"][0]["wait_for_trigger"]
assert "timeout" not in absent["sequence"][0]


def render_template(template, **variables):
    return env.from_string(template).render(**variables).strip()


def check(template, **variables):
    result = render_template(template, **variables)
    assert result in ("True", "False"), result
    return result == "True"


def entities(states):
    return dict(states=states.__getitem__, is_state=lambda key, value: states[key] == value,
                has_value=lambda key: states[key] not in ("unknown", "unavailable"))


token = render_template(new_load["then"][0]["data"]["value"], context={"id": "current"})
assert token == "LAUNDRY_EMPTIED_current"
for action, accepted in [(token, True), ("LAUNDRY_EMPTIED_old", False), ("NYX_SKIP", False)]:
    trigger = {"id": "ack", "event": {"data": {"action": action}}}
    assert check(laundry["conditions"][0], trigger=trigger,
                 **entities({flag: "on", "input_text.laundry_action": token})) == accepted
assert check(laundry["conditions"][0], trigger={"id": "recover"})
for last, away, expected, delay in [("0", False, True, 600), ("900", False, False, 500),
                                    ("away", True, False, 600), ("away", False, True, 600)]:
    remaining = int(render_template(timing["variables"]["remaining"], last=last, now=lambda: 1000, as_timestamp=int))
    args = dict(last=last, away=away, quiet=False, remaining=remaining, repeat={"index": 1})
    assert check(send["if"], **args) == expected
    assert int(render_template(wait["default"][0]["timeout"]["seconds"], **args)) == delay

for hour, minute, quiet in [(22, 59, False), (23, 0, True), (0, 0, True), (7, 59, True), (8, 0, False)]:
    clock = lambda: datetime(2026, 12, 24, hour, minute)
    assert check(timing["variables"]["quiet"], now=clock) == quiet
    assert check(night["sequence"][0]["if"], now=clock) == quiet
    for away in (True, False):
        push = literal_eval(render_template(notify["data"]["data"]["push"], quiet=quiet, away=away))
        if quiet:
            assert push == {"interruption-level": "passive"}
        else:
            assert push == {"interruption-level": "active" if away else "time-sensitive", "sound": "default"}
        assert check(send["if"], quiet=quiet, away=away, last=0, remaining=0, repeat={"index": 1})

for away in (True, False):
    marker = render_template(send["then"][1]["data"]["value"], quiet=True, away=away)
    assert marker == ("away" if away else "night")
    for last in (marker, "away", "night", "1766609999"):
        for index in (1, 2):
            assert not check(send["if"], quiet=True, away=away, last=last, remaining=0, repeat={"index": index})
    assert check(send["if"], quiet=False, away=False, last=marker, remaining=0, repeat={"index": 1})


def load_package(name):
    return yaml.safe_load(Path(name + ".yaml").read_text())


combined, shared = load_package("presence")["template"]
tracker, = combined["device_tracker"]
phone = "device_tracker.alvaros_iphone_ble_bermuda_tracker"
watch = "device_tracker.alvaros_apple_watch_ble_bermuda_tracker"
iryna = "device_tracker.irynas_iphone_ble_bermuda_tracker"
locations = ("home", "not_home", "unavailable", "unknown")
for first in locations:
    for second in locations:
        ctx = entities({phone: first, watch: second})
        available = check(tracker["availability"], **ctx)
        zones = literal_eval(render_template(tracker["in_zones"], **ctx))
        if "not_home" in (first, second):
            assert available and zones == []
        elif first == second == "home":
            assert available and zones == ["zone.home"]
        else:
            assert not available


def test_presence_migration(native):
    with tempfile.TemporaryDirectory() as tmp:
        path = Path(tmp) / ".storage/person"
        path.parent.mkdir()
        original = {"version": 2, "key": "person", "data": {"items": [
            {"id": "alvaro", "device_trackers": ["device_tracker.alvaros_iphone"], "user_id": "keep"},
            {"id": "iryna", "device_trackers": ["device_tracker.irynas_iphone"], "picture": "keep"},
            {"id": "guest", "device_trackers": []},
        ]}}
        previous = path.with_name("person.before_ble")
        if native:
            previous.write_text(json.dumps(original))
            original["data"]["items"][0]["device_trackers"] = ["device_tracker.alvaro_ble_presence"]
            original["data"]["items"][1]["device_trackers"] = ["device_tracker.irynas_iphone_ble"]
        path.write_text(json.dumps(original))
        switch = prepare["use_bermuda_presence"]
        registry = [{"entity_id": name, "platform": "bermuda"} for name in (phone, watch, iryna)]
        for missing in range(3):
            switch(Path(tmp), [dict(e, disabled_by="user" if i == missing else None) for i, e in enumerate(registry)])
            assert json.loads(path.read_text()) == original
        custom = json.loads(path.read_text())
        custom["data"]["items"][0]["device_trackers"].append("device_tracker.extra")
        path.write_text(json.dumps(custom))
        switch(Path(tmp), registry)
        assert json.loads(path.read_text()) == custom
        path.write_text(json.dumps(original))
        switch(Path(tmp), registry)
        assert json.loads(path.with_name("person.before_bermuda").read_text()) == original
        if native:
            assert json.loads(previous.read_text())["data"]["items"][0]["device_trackers"] == ["device_tracker.alvaros_iphone"]
        people = original["data"]["items"]
        assert json.loads(path.read_text())["data"]["items"] == [
            dict(people[0], device_trackers=["device_tracker." + tracker["name"].lower().replace(" ", "_")]),
            dict(people[1], device_trackers=[iryna]), people[2],
        ]
        path.write_text(json.dumps(original))
        switch(Path(tmp), registry)
        assert json.loads(path.read_text()) == original


test_presence_migration(native=False)
test_presence_migration(native=True)

household, allowed = shared["binary_sensor"]
assert "initial" not in load_package("presence")["input_boolean"]["guest_mode"]
assert household["delay_off"] == {"minutes": 3}
for first, second, result in [("home", "home", "True"), ("not_home", "home", "True"),
                              ("home", "unavailable", "True"), ("unknown", "not_home", "None"),
                              ("not_home", "unavailable", "None"), ("work", "not_home", "False")]:
    for guest in ("on", "off", "unknown", "unavailable"):
        locations = {"person.alvaro": first, "person.iryna": second, "input_boolean.guest_mode": guest}
        expected = "True" if guest == "on" or result == "True" else result if guest == "off" else "None"
        assert render_template(household["state"], **entities(locations)) == expected
        for presence in ("on", "off", "unknown", "unavailable"):
            locations["binary_sensor.household_home"] = presence
            assert check(allowed["state"], **entities(locations)) == (presence == "off" and expected == "False")

class CameraLoader(yaml.SafeLoader):
    pass


def camera_include(loader, node):
    assert loader.construct_scalar(node) == "/config/indoor-camera.json"
    return {"main": "camera.renamed", "storage": "binary_sensor.card"}


CameraLoader.add_constructor("!include", camera_include)
camera_package = yaml.load(Path("indoor-camera.yaml").read_text(), Loader=CameraLoader)
detection, offline, storage = camera_package["template"][0]["binary_sensor"]
assert "initial" not in camera_package["input_boolean"]["frigate_monitoring"]
alerts, = camera_package["automation"]
camera_ids = alerts["variables"]["camera"]
for privacy in ("on", "off", "unknown", "unavailable"):
    for enabled in ("on", "off", "unknown", "unavailable"):
        ctx = entities({"binary_sensor.indoor_camera_allowed": privacy, "input_boolean.frigate_monitoring": enabled})
        assert check(detection["state"], **ctx) == (privacy == enabled == "on")
    for heartbeat in ("unknown", "100", "199"):
        ctx = entities({"binary_sensor.indoor_detection_allowed": privacy, "input_button.indoor_camera_heartbeat": heartbeat,
                        "binary_sensor.card": "on"})
        assert check(offline["state"], **ctx, now=lambda: 200,
                     as_timestamp=lambda t, default=0: default if t == "unknown" else int(t)) == (
                         privacy == "on" and heartbeat != "199")
        assert check(storage["state"], **ctx, camera=camera_ids) == (privacy == "on")
        assert not check(storage["state"], **ctx, camera={"storage": ""})
assert offline["delay_on"] == {"minutes": 2}
guard, fresh = alerts["conditions"]
assert guard == {"condition": "state", "entity_id": "binary_sensor.indoor_detection_allowed", "state": "on"}
repeat = alerts["actions"][0]["repeat"]
assert repeat["for_each"] == ["notify.mobile_app_alvaros_iphone", "notify.mobile_app_irynas_iphone"]
assert repeat["sequence"][0] == guard
for timestamp, accept in ((198, True), (10, False)):
    trigger = {"id": "person", "from_state": {}, "to_state": {"state": timestamp}}
    assert check(fresh, trigger=trigger, now=lambda: 200, as_timestamp=lambda t, default=0: t,
                 has_value=lambda key: True) == accept
for reason in ("person", "offline", "storage"):
    payload = literal_eval(render_template(repeat["sequence"][1]["data"]["data"], trigger={"id": reason}, camera=camera_ids))
    assert payload["url"] == "/dashboard-house/indoor-camera"
    assert payload.get("entity_id") == ("camera.renamed" if reason == "person" else None)

table = load_package("dune-weaver")
assert all("initial" not in helper for helper in table["input_boolean"].values())
leave, arrive = table["automation"][0]["actions"][0]["choose"]
for presence in ("on", "off", "unknown", "unavailable"):
    ctx = entities({"binary_sensor.household_home": presence})
    assert check(leave["conditions"], **ctx) == (presence == "off")
    assert check(arrive["conditions"], **ctx) == (presence == "on")
for index, (entity, active_state, resting) in enumerate([
    ("sensor.duneweaverpro_state", "Run", ["Hold:0", "Hold"]),
    ("light.duneweaverpro_leds", "on", ["off"]),
]):
    stop = leave["sequence"][index]
    restore = arrive["sequence"][index]
    helper = stop["then"][1]["target"]["entity_id"]
    assert restore["then"][1] == {"action": "input_boolean.turn_off", "target": {"entity_id": helper}}
    for state in [active_state, *resting, "unavailable"]:
        for owned in ("on", "off"):
            ctx = entities({entity: state, helper: owned})
            assert check(stop["if"], **ctx) == (state == active_state)
            assert check(restore["if"], **ctx) == (owned == "on" and state != "unavailable")
            assert check(restore["then"][0]["if"], **ctx) == (state in resting)

tree = load_package("christmas-tree")["automation"][0]
schedule, clear_manual, choices = tree["actions"]
cutoff, manual, leave_alone, timer_reset, automatic = choices["choose"]
assert cutoff["sequence"][-1]["action"] == "light.turn_off"
assert {"trigger": "time", "at": "23:00:00", "id": "bedtime"} in tree["triggers"]


def tree_policy(hour, event, occupancy="on", previous="on", manual_date=""):
    context = entities({"binary_sensor.household_home": occupancy, "light.christmas_tree": "off",
                        "input_text.christmas_tree_manual_off": manual_date})
    context.update(now=lambda: datetime(2026, 12, 24, hour), trigger={"id": event, "from_state": {"state": previous}})
    context.update({key: check(value, **context) for key, value in schedule["variables"].items()})
    if check(cutoff["conditions"], **context):
        return "off"
    if check(manual["conditions"], **context):
        return "remember"
    if check(leave_alone["conditions"], **context):
        return "leave alone"
    return "daytime" if check(automatic["conditions"][0], **context) else "leave alone"


assert tree_policy(23, "bedtime") == "off"
assert tree_policy(23, "switched_on") == "leave alone"
assert tree_policy(0, "presence") == "leave alone"
assert tree_policy(1, "switched_off") == "leave alone"
assert tree_policy(2, "presence", "off") == "off"
assert tree_policy(3, "switched_on", "off") == "off"
assert tree_policy(5, "timer") == "off"
assert tree_policy(8, "switched_on") == "leave alone"
assert tree_policy(9, "morning") == "daytime"
assert tree_policy(22, "timer") == "daytime"
assert tree_policy(15, "presence", "off") == "off"
assert tree_policy(15, "presence", "unknown") == "leave alone"
assert tree_policy(15, "switched_off") == "remember"
assert tree_policy(15, "switched_off", previous="unavailable") == "daytime"
assert tree_policy(15, "start", manual_date="2026-12-24") == "leave alone"
assert tree_policy(15, "start", manual_date="2026-12-23") == "daytime"

tv = load_package("samsung-tv")["automation"][0]
assert tv["conditions"] == [{"condition": "state", "entity_id": "media_player.tv_living_room", "state": "off"}]
nyx = load_package("nyx-food")
assert nyx["timer"]["nyx_clean_snooze"] == {"duration": "00:30:00", "restore": True}
food, interruption = nyx["automation"]
assert [t["id"] for t in food["triggers"]] == ["vibration"]
ready, = food["conditions"]
for hour, allowed in [(7, False), (8, True), (21, True), (22, False), (0, False)]:
    settings = {"vacuum.l50_pro_ultra": "docked", "timer.nyx_clean_snooze": "idle",
                "switch.l50_pro_ultra_dnd": "on", "time.l50_pro_ultra_dnd_start": "22:00:00",
                "time.l50_pro_ultra_dnd_end": "08:00:00"}
    def can_clean():
        return check(ready["value_template"], now=lambda: datetime(2026, 12, 24, hour), **entities(settings))
    assert can_clean() == allowed
    settings["time.l50_pro_ultra_dnd_end"] = "unavailable"
    assert not can_clean()
    settings["switch.l50_pro_ultra_dnd"] = "off"
    assert can_clean()
    settings["timer.nyx_clean_snooze"] = "active"
    assert not can_clean()
    settings.update({"timer.nyx_clean_snooze": "idle", "vacuum.l50_pro_ultra": "paused"})
    assert not can_clean()
loop = food["actions"][1]["repeat"]
quiet, guard_dnd, buttons, prompt, response, outcome, dismiss, snooze = loop["sequence"]
assert quiet["repeat"]["sequence"][0]["timeout"] == "00:02:00"
assert response["timeout"] == "00:03:00"
assert dismiss["repeat"]["sequence"][0]["data"]["message"] == "clear_notification"
assert snooze["then"][0]["action"] == "timer.start"
for service, entity, suppressed in [("stop", "vacuum.l50_pro_ultra", True),
                                    ("return_to_base", "vacuum.l50_pro_ultra", True),
                                    ("start", "vacuum.l50_pro_ultra", False), ("stop", "vacuum.other", False)]:
    data = {"service": service, "service_data": {"entity_id": [entity]}}
    assert check(interruption["actions"][0]["if"], trigger={"id": "command", "event": {"data": data}}) == suppressed
assert check(interruption["actions"][0]["if"], trigger={"id": "interrupted"})
assert guard_dnd["if"][0]["conditions"] == [ready]
assert food["actions"][3] == ready
confirmation = food["actions"][-2]["then"][1]["wait_template"]
for task, state, expected in [("zone_cleaning", "cleaning", True), ("cleaning", "cleaning", False),
                              ("zone_cleaning", "docked", False)]:
    assert check(confirmation, **entities({"sensor.l50_pro_ultra_task_status": task,
                                           "vacuum.l50_pro_ultra": state})) == expected
assert food["actions"][-2]["if"][-1] == ready
for event in ["vibration", "skip", "snooze", "busy", "clean"]:
    trigger = None if event == "clean" else {"id": event}
    result = render_template(outcome["variables"]["outcome"], wait={"trigger": trigger})
    assert check(snooze["if"], outcome=result) == (event == "snooze")
    assert check(loop["until"], outcome=result) == (event != "vibration")
    assert check(food["actions"][2]["value_template"], outcome=result) == (event == "clean")
for button, event in zip(prompt["repeat"]["sequence"][0]["data"]["data"]["actions"], response["wait_for_trigger"][2:], strict=True):
    assert button["action"] == event["event_data"]["action"]
    template = buttons["variables"][event["id"]]
    assert render_template(template, context={"id": "a"}, repeat={"index": 1}) != render_template(
        template, context={"id": "a"}, repeat={"index": 2})

source = Path("dashboard.yaml").read_text()
views = yaml.safe_load(source)["views"]
assert [v["path"] for v in views] == ["home", "media", "care", "indoor-camera"]
paths = {"/dashboard-house/" + v["path"] for v in views}
assert set(re.findall(r"navigation_path: (.+)", source)) <= paths | {"/dashboard-energy-costs/electricity"}
assert "switch.living_room" not in source and "switch.washing_machine" not in source
cards = [c for v in views for s in v.get("sections", []) for c in s["cards"]]
resume, = [c for c in cards if c.get("entity") == "button.duneweaverpro_resume"]
assert resume["visibility"][0]["state"] == ["Hold", "Hold:0"]
with tempfile.TemporaryDirectory() as tmp:
    path = Path(tmp) / ".storage/lovelace.dashboard_house"
    path.parent.mkdir()
    original_card = dict(resume, name="Custom name", visibility=[dict(resume["visibility"][0], state="Hold")])
    original = {"version": 1, "key": path.name, "data": {"config": {"views": [
        {"sections": [{"cards": [original_card, {"type": "clock"}]}]},
    ]}}}
    path.write_text(json.dumps(original))
    prepare["fix_resume_visibility"](Path(tmp))
    assert json.loads(path.with_name(path.name + ".before_resume").read_text()) == original
    updated = json.loads(path.read_text())
    assert updated["data"]["config"]["views"][0]["sections"][0]["cards"] == [
        dict(resume, name="Custom name"), {"type": "clock"}]
    path.write_text(json.dumps(original))
    prepare["fix_resume_visibility"](Path(tmp))
    assert json.loads(path.read_text()) == original

def check_camera(section, detail, entity, preview):
    heading, feed, hidden = section["cards"]
    assert feed["visibility"] == [{"condition": "state", "entity": "binary_sensor.indoor_camera_allowed", "state": "on"}]
    assert hidden["visibility"] == [{"condition": "state", "entity": "binary_sensor.indoor_camera_allowed", "state_not": "on"}]
    assert heading["heading"] == "Indoor camera"
    assert feed["type"] == "picture-entity" and feed["camera_view"] == "live" and feed["entity"] == preview
    assert feed["tap_action"] == {"action": "navigate", "navigation_path": "/dashboard-house/indoor-camera"}
    assert detail["path"] == "indoor-camera" and detail["subview"] is True
    assert detail["back_path"] == "/dashboard-house/home" and detail["type"] == "panel"
    gate, = detail["cards"]
    assert gate["type"] == "conditional" and gate["conditions"] == feed["visibility"]
    stack = gate["card"]
    assert stack["type"] == "vertical-stack"
    live, grid = stack["cards"]
    assert live["type"] == "picture-entity" and live["entity"] == entity and live["camera_view"] == "live"
    assert grid["type"] == "grid" and grid["columns"] == 5 and not grid["square"]
    assert [button["name"] for button in grid["cards"]] == ["Left", "Up", "Stop", "Down", "Right"]
    for button in grid["cards"]:
        action = button["tap_action"]
        assert action["action"] == "perform-action" and action["perform_action"] == "onvif.ptz"
        assert action["target"] == {"entity_id": entity}
        name = button["name"]
        if name == "Stop":
            assert action["data"] == {"move_mode": "Stop"}
        else:
            axis = "pan" if name in ("Left", "Right") else "tilt"
            assert action["data"] == {
                axis: name.upper(), "move_mode": "ContinuousMove", "continuous_duration": 0.3, "speed": 0.5
            }


assert "onvif.ptz" not in json.dumps(views[0])
check_camera(views[0]["sections"][-1], views[-1], "camera.dining_room_eufy_indoor_cam_2k_pan_tilt_profile_0",
             "camera.eufy_indoor_profile_1")
with tempfile.TemporaryDirectory() as tmp:
    path = Path(tmp) / ".storage/lovelace.dashboard_house"
    path.parent.mkdir()
    previous = path.with_name(path.name + ".before_indoor_camera")
    interim = path.with_name(path.name + ".before_indoor_camera_preview")
    backup = path.with_name(path.name + ".before_indoor_camera_subview")
    eufy = {"platform": "onvif", "entity_id": "camera.renamed", "unique_id": "eufy-main", "device_id": "indoor"}
    sub = dict(eufy, entity_id="camera.small", unique_id="eufy-sub")
    unrelated = dict(eufy, entity_id="camera.profile_0", unique_id="another-main")
    fingerprints = [hashlib.sha256(key).hexdigest() for key in (b"onvif.camera.eufy-main", b"onvif.camera.eufy-sub")]

    notification_ids = prepare["camera_notifications"]
    assert notification_ids([eufy, sub], *fingerprints) == {"main": "camera.renamed", "storage": "camera.small"}
    assert notification_ids([dict(eufy, disabled_by="user"), sub, sub], *fingerprints) == {"main": "", "storage": ""}

    def migrate(entities):
        prepare["add_indoor_camera"](Path(tmp), Path("dashboard.yaml"), entities, fingerprints)

    def unchanged(registry):
        before = path.read_bytes()
        migrate(registry)
        assert not backup.exists() and path.read_bytes() == before

    custom = {"type": "grid", "cards": [{"type": "picture-entity", "entity": "camera.profile_0"}]}
    home = {"path": "home", "title": "Custom", "type": "sections", "sections": [custom]}
    original = {"version": 1, "key": path.name, "data": {"config": {"views": [{"path": "other"}, home]}}}
    path.write_text(json.dumps(original))
    valid = [sub, unrelated, eufy]
    invalid = [[], [unrelated], [eufy, dict(sub, device_id="other")], [eufy, dict(sub, entity_id="camera.renamed")]]
    for profile, other in ((eufy, sub), (sub, eufy)):
        invalid.extend([[other, unrelated], [other, dict(profile, disabled_by="integration")],
                        [other, profile, dict(profile, entity_id="camera.duplicate")],
                        [other, dict(profile, platform="generic")]])
    for registry in invalid:
        unchanged(registry)
    migrate(valid)
    updated = json.loads(path.read_text())
    assert json.loads(backup.read_text()) == original
    backup.unlink()
    unchanged(valid)
    saved_views = updated["data"]["config"]["views"]
    detail = saved_views.pop()
    section = saved_views[1]["sections"].pop()
    check_camera(section, detail, "camera.renamed", "camera.small")
    assert updated == original
    path.write_text(json.dumps(original))
    previous.write_bytes(path.read_bytes())
    unchanged(valid)
    interim.write_bytes(path.read_bytes())
    unchanged(valid)
    interim.unlink()

    heading, feed, hidden = section["cards"]
    section["cards"].pop()
    visibility = feed.pop("visibility")
    grid = detail["cards"][0]["card"]["cards"][1]
    heading["heading"] = "Custom heading"
    grid["cards"][0]["tap_action"]["data"]["speed"] = 0.2
    feed.update(entity="camera.renamed", name="Custom feed", tap_action={"action": "more-info"})
    home["sections"].insert(0, section)
    section["cards"].append({"type": "clock"})
    path.write_text(json.dumps(original))
    unchanged(valid)  # Removed controls.
    section["cards"].append(grid)
    for duplicate in (feed, grid):
        section["cards"].append(duplicate)
        path.write_text(json.dumps(original))
        unchanged(valid)
        section["cards"].pop()
    saved_views = original["data"]["config"]["views"]
    saved_views.append({"path": "indoor-camera", "title": "Custom"})
    path.write_text(json.dumps(original))
    unchanged(valid)
    saved_views.pop()
    feed["tap_action"] = {"action": "none"}
    path.write_text(json.dumps(original))
    unchanged(valid)

    for old_entity, tap in (("camera.renamed", {"action": "more-info"}),
                            ("camera.small", {"action": "more-info", "entity": "camera.renamed"})):
        feed.update(entity=old_entity, tap_action=tap)
        path.write_text(json.dumps(original))
        if old_entity == "camera.small":
            interim.write_bytes(path.read_bytes())
        for registry in invalid:
            unchanged(registry)
        before = path.read_bytes()
        migrate(valid)
        assert backup.read_bytes() == before
        result = json.loads(path.read_text())
        migrated = result["data"]["config"]["views"].pop()
        assert migrated == detail
        assert path.read_text().count("onvif.ptz") == 5
        assert "onvif.ptz" not in json.dumps(result)
        expected = json.loads(before)
        expected_cards = expected["data"]["config"]["views"][1]["sections"][0]["cards"]
        expected_cards.pop()
        expected_cards.insert(2, hidden)
        expected_cards[1].update(entity="camera.small", visibility=visibility, tap_action={
            "action": "navigate", "navigation_path": "/dashboard-house/indoor-camera"})
        assert result == expected
        path.write_bytes(before)
        migrate(valid)
        assert path.read_bytes() == backup.read_bytes() == before
        backup.unlink()
    assert interim.read_bytes() == before
    home["sections"].pop(0)
    assert json.loads(previous.read_text()) == original

with tempfile.TemporaryDirectory() as tmp:
    path = Path(tmp) / ".storage/lovelace.dashboard_house"
    path.parent.mkdir()
    backup = path.with_name(path.name + ".before_guest_mode")
    old = json.loads(json.dumps(views))
    badge = old[0]["badges"].pop()
    assert badge["entity"] == "input_boolean.guest_mode" and badge["tap_action"] == {"action": "toggle"}
    cards_before = old[0]["sections"][-1]["cards"]
    cards_before.pop()
    cards_before[1].pop("visibility")
    old[-1]["cards"][0] = old[-1]["cards"][0]["card"]
    doc = {"version": 1, "key": path.name, "data": {"config": {"views": old}}}
    path.write_text(json.dumps(doc))
    prepare["add_guest_mode"](Path(tmp), Path("dashboard.yaml"))
    assert json.loads(backup.read_text()) == doc
    assert json.loads(path.read_text())["data"]["config"]["views"] == views
    old.pop()
    old[0]["sections"].pop()
    path.write_text(json.dumps(doc))
    prepare["add_guest_mode"](Path(tmp), Path("dashboard.yaml"))
    assert json.loads(path.read_text()) == doc
    backup.unlink()
    prepare["add_guest_mode"](Path(tmp), Path("dashboard.yaml"))
    old[0]["badges"].append(badge)
    assert json.loads(path.read_text()) == doc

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
