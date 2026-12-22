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
    if storage.is_symlink() or path.is_symlink() or not path.is_file() or backup.exists():
        return
    doc = json.loads(path.read_text())
    if doc.get("key") != "person" or doc.get("version") != 2:
        return
    people = {item["id"]: item for item in doc["data"]["items"]}
    combined = "device_tracker.alvaro_ble_presence"
    if (storage / "person.before_ble").exists():
        expected = {"alvaro": combined, "iryna": "device_tracker.irynas_iphone_ble"}
    else:
        expected = {"alvaro": "device_tracker.alvaros_iphone", "iryna": "device_tracker.irynas_iphone"}
    if any(people.get(key, {}).get("device_trackers") != [old] for key, old in expected.items()):
        return
    enabled = {e["entity_id"] for e in entities if e["platform"] == "bermuda" and not e.get("disabled_by")}
    iryna = "device_tracker.irynas_iphone_ble_bermuda_tracker"
    if not {"device_tracker.alvaros_iphone_ble_bermuda_tracker",
            "device_tracker.alvaros_apple_watch_ble_bermuda_tracker", iryna} <= enabled:
        return
    people["alvaro"]["device_trackers"] = [combined]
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
    if grid.get("type") != "grid" or len(grid.get("cards", [])) != len(controls["cards"]):
        return False
    for button, expected in zip(grid["cards"], controls["cards"]):
        action = button.get("tap_action", {})
        reference = expected["tap_action"]
        if any(action.get(k) != reference[k] for k in ("action", "perform_action", "target")):
            return False
        # Keep UI changes to labels, speed and duration, but require all five movements.
        if any(action.get("data", {}).get(k) != reference["data"].get(k) for k in ("pan", "tilt", "move_mode")):
            return False
    return True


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
        _, preview_card, hidden = section["cards"]
        stack = detail["cards"][0]["card"]["cards"]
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
            feed.setdefault("visibility", []).extend(preview_card["visibility"])
            section["cards"].insert(section["cards"].index(feed) + 1, hidden)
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
        changed = False
        if not contains_value(view, {badge["entity"]}):
            view.setdefault("badges", []).append(badge)
            changed = True

        # A previous subview migration may have run before guest mode existed.
        detail, = [v for v in defaults if v["path"] == "indoor-camera"]
        gate, = detail["cards"]
        section, = [s for s in home["sections"] if s["cards"][0].get("heading") == "Indoor camera"]
        _, preview, hidden = section["cards"]
        for section in view["sections"]:
            cards = section.get("cards", [])
            for card in list(cards):
                if card.get("type") != "picture-entity" or card.get("tap_action") != preview["tap_action"]:
                    continue
                rules = card.setdefault("visibility", [])
                if gate["conditions"][0] not in rules:
                    rules.extend(gate["conditions"])
                    if hidden not in cards:
                        cards.insert(cards.index(card) + 1, hidden)
                    changed = True
        for existing in views:
            if existing.get("path") != detail["path"]:
                continue
            for index, card in enumerate(existing.get("cards", [])):
                if card.get("type") == "vertical-stack":
                    existing["cards"][index] = dict(gate, card=card)
                    changed = True
        return changed

    update_home(data, "guest_mode", edit)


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
    camera_file.write_text(json.dumps(camera))
    print(json.dumps(result))
