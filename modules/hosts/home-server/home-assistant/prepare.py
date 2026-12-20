"""Prepare the Pi's shared HomeKit filter while Home Assistant is stopped."""
import hashlib
import json
from pathlib import Path
import sys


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


if __name__ == "__main__":
    data, allowlist = map(Path, sys.argv[1:])
    retire_editor_copy(data)
    try:
        registry = json.loads((data / ".storage/core.entity_registry").read_text())
        result = homekit_filter(registry["data"]["entities"], json.loads(allowlist.read_text()))
    except (OSError, ValueError, KeyError, TypeError):
        print("Cannot resolve HomeKit list, excluding all entities", file=sys.stderr)
        result = {"exclude_entity_globs": ["*.*"]}
    print(json.dumps(result))
