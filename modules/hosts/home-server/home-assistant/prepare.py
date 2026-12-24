"""Prepare the Pi’s Home Assistant files while the container is stopped."""
import hashlib
import json
from pathlib import Path
import sys
import tempfile

import yaml


def entity_fingerprint(entity):
    domain = entity["entity_id"].partition(".")[0]
    key = f"{entity['platform']}.{domain}.{entity['unique_id']}"
    return hashlib.sha256(key.encode()).hexdigest()


def homekit_filter(entities, allowed):
    matches = {key: [] for key in allowed}
    for entity in entities:
        fingerprint = entity_fingerprint(entity)
        if fingerprint in matches:
            matches[fingerprint].append(entity)

    selected = []
    for candidates in matches.values():
        if len(candidates) == 1 and not candidates[0].get("disabled_by"):
            selected.append(candidates[0]["entity_id"])
        else:
            print("Missing, disabled or ambiguous HomeKit entity", file=sys.stderr)
    # An empty include list would expose all supported entities.
    return {"include_entities": selected} if selected else {"exclude_entity_globs": ["*.*"]}


def retire_editor_copy(data):
    # Only archive the exact five automations now restored as packages.
    editor = data / "automations.yaml"
    backup = data / "automations.before-packages.yaml.bak"
    if editor.is_file() and not editor.is_symlink() and not backup.exists():
        content = editor.read_bytes()
        if hashlib.sha256(content).hexdigest() == "c9dace481ea83eb06061bb1de01e21bb2cea24c54f834008d3add4adac7828fd":
            with backup.open("xb") as file:
                file.write(content)
            editor.write_text("[]\n")


OVERVIEW = "{% from 'energy.jinja' import overview %}{{ overview() }}"


def save_storage(doc, path, backup):
    storage = path.parent
    # Keep the original inode as a backup and a marker so later UI edits stick.
    with tempfile.NamedTemporaryFile(dir=storage, mode="w", delete=False) as f:
        tmp = Path(f.name)
        try:
            json.dump(doc, f, ensure_ascii=False, indent=2)
            f.flush()
            backup.hardlink_to(path)
            tmp.replace(path)
        finally:
            tmp.unlink(missing_ok=True)


def use_bermuda_presence(data, entities):
    storage = data / ".storage"
    path = storage / "person"
    backup = storage / "person.before_bermuda"
    if storage.is_symlink() or path.is_symlink() or not path.is_file():
        return
    doc = json.loads(path.read_text())
    if doc.get("key") != "person" or doc.get("version") != 2:
        return
    people = {item["id"]: item for item in doc["data"]["items"]}
    combined = "device_tracker.alvaro_ble_presence"
    phone = "device_tracker.alvaros_iphone_ble_bermuda_tracker"
    iryna = "device_tracker.irynas_iphone_ble_bermuda_tracker"
    enabled = {e["entity_id"] for e in entities if e["platform"] == "bermuda" and not e.get("disabled_by")}
    if phone not in enabled:
        return
    if backup.exists():
        backup = storage / "person.before_phone_only"
        trackers = people.get("alvaro", {}).get("device_trackers", [])
        watch = "device_tracker.alvaros_iphone_apple_watch"
        if backup.exists() or sorted(trackers) not in ([combined], sorted([combined, watch])):
            return
        people["alvaro"]["device_trackers"] = [phone]
        save_storage(doc, path, backup)
        return
    if iryna not in enabled:
        return
    if (storage / "person.before_ble").exists():
        expected = {"alvaro": combined, "iryna": "device_tracker.irynas_iphone_ble"}
    else:
        expected = {"alvaro": "device_tracker.alvaros_iphone", "iryna": "device_tracker.irynas_iphone"}
    if any(people.get(key, {}).get("device_trackers") != [old] for key, old in expected.items()):
        return
    people["alvaro"]["device_trackers"] = [phone]
    people["iryna"]["device_trackers"] = [iryna]
    save_storage(doc, path, backup)


def fix_resume_visibility(data):
    storage = data / ".storage"
    dashboard = storage / "lovelace.dashboard_house"
    backup = storage / "lovelace.dashboard_house.before_resume"
    if storage.is_symlink() or dashboard.is_symlink() or not dashboard.is_file() or backup.exists():
        return
    doc = json.loads(dashboard.read_text())
    if doc.get("key") != dashboard.name or doc.get("version") != 1:
        return
    for view in doc["data"]["config"]["views"]:
        for section in view.get("sections", []):
            for card in section.get("cards", []):
                if card.get("entity") != "button.duneweaverpro_resume":
                    continue
                for rule in card.get("visibility", []):
                    if rule == {"condition": "state", "entity": "sensor.duneweaverpro_state", "state": "Hold"}:
                        rule["state"] = ["Hold", "Hold:0"]
                        save_storage(doc, dashboard, backup)
                        return


def update_home(data, marker, edit):
    storage = data / ".storage"
    dashboard = storage / "lovelace.dashboard_house"
    backup = storage / f"lovelace.dashboard_house.before_{marker}"
    if storage.is_symlink() or dashboard.is_symlink() or not dashboard.is_file() or backup.exists():
        return
    doc = json.loads(dashboard.read_text())
    if doc.get("key") != dashboard.name or doc.get("version") != 1:
        return
    views = doc["data"]["config"]["views"]
    for view in views:
        if view.get("path") != "home":
            continue
        if view.get("type") == "sections" and view.get("sections") and edit(view, views):
            save_storage(doc, dashboard, backup)
        return


def add_energy_summary(data, recovery):
    def edit(view, _views):
        storage = data / ".storage"
        card = view.get("header", {}).get("card", {})
        content = card.get("content", "")
        if (storage / "lovelace.dashboard_house.before_energy").exists() and OVERVIEW not in content:
            return
        cards = view["sections"][0]["cards"]
        defaults = yaml.safe_load(recovery.read_text())["views"][0]["sections"][0]["cards"]
        tiles = defaults[:3]
        if any(c.get("entity") in {t["entity"] for t in tiles[1:]}
               for section in view["sections"] for c in section.get("cards", [])):
            return
        if OVERVIEW in content:
            card["content"] = content.replace(OVERVIEW, "").rstrip() + "\n"
        cards[:0] = tiles
        return True

    update_home(data, "energy_tiles", edit)


# Profile names repeat across ONVIF devices and HA entity IDs can be renamed.
EUFY_MAIN = "e293752ea896ffc7486f255c2c6aee4ab1bb7ecc88f993c20b60fc0f85df5652"
EUFY_PREVIEW = "6dd9cd0fd0c0046fc431259a8c2f7df38b6760ca2b2cd0e0a242e1f94f927f46"
EUFY_STORAGE = "df8b541ab0a2081d46ab2ee572c4df01a1274d2e9c2659631f784716c4f7246e"


def camera_notifications(entities, main=EUFY_MAIN, storage=EUFY_STORAGE):
    result = {}
    for name, fingerprint in (("main", main), ("storage", storage)):
        matches = [e for e in entities if entity_fingerprint(e) == fingerprint]
        result[name] = matches[0]["entity_id"] if len(matches) == 1 and not matches[0].get("disabled_by") else ""
    return result


def contains_value(value, ids, skip=None):
    if value is skip:
        return False
    if isinstance(value, dict):
        return contains_value(list(value.values()), ids, skip)
    if isinstance(value, list):
        return any(contains_value(item, ids, skip) for item in value)
    return value in ids


def matches_controls(grid, controls):
    buttons = grid.get("cards", [])
    if grid.get("type") != "grid" or len(buttons) not in (4, 5):
        return False
    expected = list(controls["cards"])
    if len(buttons) == 5:
        stop = dict(expected[0]["tap_action"], data={"move_mode": "Stop"})
        expected.insert(2, {"tap_action": stop})
    for button, reference in zip(buttons, expected, strict=True):
        action = button.get("tap_action", {})
        target = reference["tap_action"]
        if any(action.get(k) != target[k] for k in ("action", "perform_action", "target")):
            return False
        if any(action.get("data", {}).get(k) != target["data"].get(k) for k in ("pan", "tilt", "move_mode")):
            return False
    return True


def shorten_steps(grid, controls):
    if len(grid["cards"]) == 5:
        grid["cards"].pop(2)
        grid["columns"] = controls["columns"]
    for button, reference in zip(grid["cards"], controls["cards"], strict=True):
        settings = button["tap_action"]["data"]
        # Keep custom timings. HA automatically stops a timed ContinuousMove.
        if settings.get("continuous_duration") == 0.3:
            settings["continuous_duration"] = reference["tap_action"]["data"]["continuous_duration"]


def camera_steps(data, recovery, main):
    def edit(_home, views):
        details = [v for v in views if v.get("path") == "indoor-camera"]
        if not main or len(details) != 1 or len(details[0].get("cards", [])) != 1:
            return
        stack = details[0]["cards"][0]
        if stack.get("type") == "conditional":
            stack = stack["card"]
        if stack.get("type") != "vertical-stack" or len(stack.get("cards", [])) != 2:
            return
        live, grid = stack["cards"]
        if live.get("entity") != main or len(grid.get("cards", [])) != 5:
            return
        detail, = [v for v in yaml.safe_load(recovery.read_text())["views"] if v["path"] == "indoor-camera"]
        controls = detail["cards"][0]["cards"][1]
        for button in controls["cards"]:
            button["tap_action"]["target"]["entity_id"] = main
        if matches_controls(grid, controls):
            shorten_steps(grid, controls)
            return True

    update_home(data, "camera_steps", edit)


def add_indoor_camera(data, recovery, entities, fingerprints=(EUFY_MAIN, EUFY_PREVIEW)):
    def edit(view, views):
        cameras = [e for e in entities if e["platform"] == "onvif" and e["entity_id"].startswith("camera.")]
        profiles = []
        for fingerprint in fingerprints:
            matches = [e for e in cameras if entity_fingerprint(e) == fingerprint]
            if len(matches) != 1 or matches[0].get("disabled_by"):
                print("Missing, disabled or ambiguous Eufy stream", file=sys.stderr)
                return
            profiles.append(matches[0])
        main, preview = profiles
        if not main.get("device_id") or main["device_id"] != preview.get("device_id"):
            return
        main_id, preview_id = main["entity_id"], preview["entity_id"]
        if main_id == preview_id:
            return

        defaults = yaml.safe_load(recovery.read_text())["views"]
        home, = [v for v in defaults if v["path"] == "home"]
        detail, = [v for v in defaults if v["path"] == "indoor-camera"]
        if any(v.get("path") == detail["path"] for v in views):
            return
        section, = [s for s in home["sections"] if s["cards"][0].get("heading") == "Indoor camera"]
        _, preview_card, power = section["cards"]
        stack = detail["cards"][0]["cards"]
        live, controls = stack
        ids = {main_id, preview_id, live["entity"], preview_card["entity"]}
        live["entity"] = main_id
        for button in controls["cards"]:
            button["tap_action"]["target"]["entity_id"] = main_id

        feeds = [(s, c) for s in view["sections"] for c in s.get("cards", [])
                 if c.get("type") == "picture-entity" and c.get("entity") in ids]
        if not feeds:
            # Both earlier layouts left backups. Absence after either means a UI removal.
            if any((data / ".storage" / f"lovelace.dashboard_house.before_{marker}").exists()
                   for marker in ("indoor_camera", "indoor_camera_preview")):
                return
            if contains_value(views, ids | {"Indoor camera"}):
                return
            preview_card["entity"] = preview_id
            if contains_value(views, {power["entity"]}):
                section["cards"].remove(power)
            view["sections"].append(section)
        elif len(feeds) == 1:
            section, feed = feeds[0]
            actions = {main_id: {"action": "more-info"}, preview_id: {"action": "more-info", "entity": main_id}}
            if (feed.get("camera_view") != "live" or feed["entity"] not in actions
                    or feed.get("tap_action") != actions[feed["entity"]]):
                return
            grids = [c for c in section["cards"] if matches_controls(c, controls)]
            if len(grids) != 1:
                return
            grid = grids[0]
            section["cards"].remove(grid)
            feed.update(entity=preview_id, tap_action=preview_card["tap_action"])
            # Leave conflicting feeds or controls for the user to reconcile.
            if contains_value(views, ids, skip=feed):
                return
            if not contains_value(views, {power["entity"]}):
                section["cards"].insert(section["cards"].index(feed) + 1, power)
            shorten_steps(grid, controls)
            grid.pop("grid_options", None)
            stack[1] = grid
        else:
            return
        views.append(detail)
        return True

    update_home(data, "indoor_camera_subview", edit)


def add_guest_mode(data, recovery):
    def edit(view, views):
        defaults = yaml.safe_load(recovery.read_text())["views"]
        home, = [v for v in defaults if v["path"] == "home"]
        badge, = [b for b in home["badges"] if b.get("entity") == "input_boolean.guest_mode"]
        if not contains_value(view, {badge["entity"]}):
            view.setdefault("badges", []).append(badge)
            return True

    update_home(data, "guest_mode", edit)


def camera_power(data, recovery):
    gate = {"condition": "state", "entity": "binary_sensor.indoor_camera_allowed", "state": "on"}
    timer = "timer.furbo_test"
    furbo_gate = {"condition": "or", "conditions": [gate, {"condition": "and", "conditions": [
        dict(gate, state="off"),
        dict(gate, entity="input_boolean.guest_mode", state="off"),
        dict(gate, entity=timer, state="active"),
    ]}]}

    def edit(view, views):
        home, = [v for v in yaml.safe_load(recovery.read_text())["views"] if v["path"] == "home"]
        section, = [s for s in home["sections"] if s["cards"][0].get("heading") == "Indoor camera"]
        _, preview, tile = section["cards"]
        changed = False
        for section in view["sections"]:
            cards = section.get("cards", [])
            for card in list(cards):
                kind = card.get("type")
                if (kind == "markdown" and card.get("content") in {
                        "Camera preview hidden · Home, guest mode or presence uncertain",
                        "Furbo test unavailable · Guest mode or occupancy unknown",
                }) or (kind == "tile" and card.get("entity") == timer
                       and card.get("tap_action", {}).get("perform_action") in ("timer.start", "timer.cancel")):
                    cards.remove(card)
                    changed = True
                    continue
                if kind != "picture-entity":
                    continue
                rules = card.get("visibility", [])
                if card.get("tap_action") == preview["tap_action"] and gate in rules:
                    name, rule = "Eufy", gate
                elif furbo_gate in rules:
                    name, rule = "Furbo", furbo_gate
                else:
                    continue
                rules.remove(rule)
                if not rules:
                    card.pop("visibility")
                plug = f"switch.{name.lower()}_camera_power"
                if not contains_value(views, {plug}):
                    power = dict(tile, entity=plug, name=f"{name} power",
                                 visibility=[dict(tile["visibility"][0], entity=plug)])
                    cards.insert(cards.index(card) + 1, power)
                changed = True
        for detail in views:
            if detail.get("path") != "indoor-camera":
                continue
            for index, card in enumerate(detail.get("cards", [])):
                if (card.get("type") == "conditional" and gate in card.get("conditions", [])
                        and card.get("card", {}).get("type") == "vertical-stack"):
                    card["conditions"].remove(gate)
                    if not card["conditions"]:
                        detail["cards"][index] = card["card"]
                    changed = True
        return changed

    update_home(data, "camera_power", edit)


if __name__ == "__main__":
    data, allowlist, recovery, camera_file = map(Path, sys.argv[1:])
    retire_editor_copy(data)
    try:
        fix_resume_visibility(data)
    except (OSError, ValueError, KeyError, TypeError, AttributeError):
        print("Could not update Dune Weaver resume visibility", file=sys.stderr)
    try:
        add_energy_summary(data, recovery)
    except (OSError, ValueError, KeyError, TypeError, AttributeError):
        print("Could not add energy totals to Our home", file=sys.stderr)
    camera = camera_notifications([])
    try:
        registry = json.loads((data / ".storage/core.entity_registry").read_text())
        camera = camera_notifications(registry["data"]["entities"])
        result = homekit_filter(registry["data"]["entities"], json.loads(allowlist.read_text()))
    except (OSError, ValueError, KeyError, TypeError):
        print("Cannot resolve HomeKit list, excluding all entities", file=sys.stderr)
        result = {"exclude_entity_globs": ["*.*"]}
    else:
        try:
            use_bermuda_presence(data, registry["data"]["entities"])
        except (OSError, ValueError, KeyError, TypeError, AttributeError):
            print("Could not switch presence trackers to Bluetooth", file=sys.stderr)
        try:
            add_indoor_camera(data, recovery, registry["data"]["entities"])
        except (OSError, ValueError, KeyError, TypeError, AttributeError, IndexError, yaml.YAMLError):
            print("Could not update indoor camera on Our home", file=sys.stderr)
    try:
        add_guest_mode(data, recovery)
    except (OSError, ValueError, KeyError, TypeError, AttributeError, IndexError, yaml.YAMLError):
        print("Could not update guest mode on Our home", file=sys.stderr)
    try:
        camera_power(data, recovery)
    except (OSError, ValueError, KeyError, TypeError, AttributeError, IndexError, yaml.YAMLError):
        print("Could not update camera power controls on Our home", file=sys.stderr)
    try:
        camera_steps(data, recovery, camera["main"])
    except (OSError, ValueError, KeyError, TypeError, AttributeError, IndexError, yaml.YAMLError):
        print("Could not shorten Eufy camera movements", file=sys.stderr)
    camera_file.write_text(json.dumps(camera))
    print(json.dumps(result))
