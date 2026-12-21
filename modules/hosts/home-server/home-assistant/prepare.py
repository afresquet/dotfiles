"""Prepare the Pi’s Home Assistant files while the container is stopped."""
import hashlib
import json
from pathlib import Path
import sys
import tempfile

import yaml


def homekit_filter(entities, allowed):
    matches = {key: [] for key in allowed}
    for entity in entities:
        domain = entity["entity_id"].partition(".")[0]
        key = f"{entity['platform']}.{domain}.{entity['unique_id']}"
        fingerprint = hashlib.sha256(key.encode()).hexdigest()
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


def add_energy_summary(data, recovery):
    storage = data / ".storage"
    dashboard = storage / "lovelace.dashboard_house"
    backup = storage / "lovelace.dashboard_house.before_energy_tiles"
    if storage.is_symlink() or dashboard.is_symlink() or not dashboard.is_file() or backup.exists():
        return
    doc = json.loads(dashboard.read_text())
    if doc.get("key") != dashboard.name or doc.get("version") != 1:
        return
    for view in doc["data"]["config"]["views"]:
        if view.get("path") != "home":
            continue
        card = view.get("header", {}).get("card", {})
        content = card.get("content", "")
        if (storage / "lovelace.dashboard_house.before_energy").exists() and OVERVIEW not in content:
            return
        if view.get("type") != "sections" or not view.get("sections"):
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
        save_storage(doc, dashboard, backup)
        return


if __name__ == "__main__":
    data, allowlist, recovery = map(Path, sys.argv[1:])
    retire_editor_copy(data)
    try:
        fix_resume_visibility(data)
    except (OSError, ValueError, KeyError, TypeError, AttributeError):
        print("Could not update Dune Weaver resume visibility", file=sys.stderr)
    try:
        add_energy_summary(data, recovery)
    except (OSError, ValueError, KeyError, TypeError, AttributeError):
        print("Could not add energy totals to Our home", file=sys.stderr)
    try:
        registry = json.loads((data / ".storage/core.entity_registry").read_text())
        result = homekit_filter(registry["data"]["entities"], json.loads(allowlist.read_text()))
    except (OSError, ValueError, KeyError, TypeError):
        print("Cannot resolve HomeKit list, excluding all entities", file=sys.stderr)
        result = {"exclude_entity_globs": ["*.*"]}
    else:
        try:
            use_bermuda_presence(data, registry["data"]["entities"])
        except (OSError, ValueError, KeyError, TypeError, AttributeError):
            print("Could not switch presence trackers to Bluetooth", file=sys.stderr)
    print(json.dumps(result))
