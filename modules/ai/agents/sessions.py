"""Unattended sessions of the coding agents, one function per agent: the
Python half of agents.nix, which writes the `agent` each one takes (its
executable, credentials, model, and each phase's confinement in that agent's
own form).

session() returns what the caller needs to run one non-interactive session
that ends in output matching a JSON schema: the command, the environment to
add, what to feed stdin, and a function that reads the result out of the
transcript (the command's stdout).
"""

import json
import threading
from pathlib import Path


def session(agent, phase, prompt, cwd, out, schema, write, protect):
    """One `phase` session of `agent` in `cwd`, files it needs going to
    `out`. A phase that may write also gets the `write` paths; the `protect`
    paths stay read-only in every phase, whatever else allows them.

    Returns (cmd, env, stdin, read); read(transcript) gives the structured
    output, or None, and why."""
    return SESSIONS[agent["name"]](agent, phase, prompt, Path(cwd), out, schema, write, protect)


def model_args(agent):
    return ["--model", agent["model"]] if agent["model"] else []


def claude_session(agent, phase, prompt, cwd, out, schema, write, protect):
    """Claude Code in print mode; `phases` holds each phase's arguments."""
    args = list(agent["phases"][phase])
    # Claude Code protects .git/config and .git/hooks itself, but not a
    # clone that is laid out differently. Its file tools run outside Seatbelt,
    # so protected paths go into both sandbox denyWrite and permissions.deny.
    i = args.index("--settings") + 1
    settings = json.loads(Path(args[i]).read_text())
    fs = settings.setdefault("sandbox", {}).setdefault("filesystem", {})
    if fs.get("allowWrite"):
        fs["allowWrite"] = [*fs["allowWrite"], str(cwd), *write]
    fs["denyWrite"] = [*fs.get("denyWrite", []), *protect]
    perms = settings.setdefault("permissions", {})
    deny = list(perms.get("deny", []))
    for p in protect:
        deny.extend([f"Edit(/{p})", f"Edit(/{p}/**)", f"Write(/{p})", f"Write(/{p}/**)"])
    perms["deny"] = deny
    args[i] = str(out / f"{phase}-settings.json")
    Path(args[i]).write_text(json.dumps(settings))
    cmd = [
        agent["exe"], "-p",
        *model_args(agent),
        "--output-format", "stream-json", "--verbose",
        "--json-schema", json.dumps(schema),
        "--add-dir", str(out),
        *args,
    ]
    # Whitespace anywhere is dropped: a token copied from a terminal often
    # comes with a line break where it wrapped.
    env = {"CLAUDE_CODE_OAUTH_TOKEN": "".join(Path(agent["credentialFile"]).read_text().split())}

    def read(transcript):
        result = None
        for line in transcript.read_text().splitlines():
            try:
                event = json.loads(line)
            except ValueError:
                continue
            if event.get("type") == "result":
                result = event
        return (result or {}).get("structured_output"), result and result.get("subtype")

    return cmd, env, prompt, read


CODEX_AUTH = threading.Lock()


def codex_session(agent, phase, prompt, cwd, out, schema, write, protect):
    """`codex exec`; `phases` holds each phase's permission profile."""
    home = Path(agent["stateDir"])
    # Codex rewrites auth.json whenever it refreshes the login, so the secret
    # only seeds it: delete the file to seed it again after a new login.
    with CODEX_AUTH:
        auth = home / "auth.json"
        if not auth.exists():
            home.mkdir(mode=0o700, exist_ok=True)
            auth.touch(mode=0o600)
            auth.write_text(Path(agent["credentialFile"]).read_text())
    profile = json.loads(json.dumps(agent["phases"][phase]))
    fs = profile.setdefault("filesystem", {})
    if "write" in fs.values():
        # Codex keeps a worktree's git directory read-only unless it is named.
        for path in write:
            fs[path] = "write"
    for path in protect:
        fs[path] = "read"
    schema_file, last = out / f"{phase}-schema.json", out / f"{phase}.json"
    schema_file.write_text(json.dumps(strict(schema)))
    last.unlink(missing_ok=True)
    cmd = [
        agent["exe"], "exec", "--json",
        *model_args(agent),
        # Nothing but what is passed here: no config.toml, no asking.
        "--ignore-user-config", "--skip-git-repo-check",
        # Without the proxy the profile's domains aren't enforced.
        "--enable", "network_proxy",
        "-c", 'approval_policy="never"',
        "-c", 'default_permissions="agent"',
        "-c", f"permissions.agent={toml(profile)}",
        "--output-schema", str(schema_file),
        "--output-last-message", str(last),
    ]

    def read(_transcript):
        try:
            return drop_nulls(json.loads(last.read_text())), "ok"
        except (OSError, ValueError) as e:
            return None, e

    return cmd, {"CODEX_HOME": str(home)}, prompt, read


def toml(value):
    """A TOML inline value, for codex's `-c key=value`."""
    if isinstance(value, dict):
        return "{" + ", ".join(f"{json.dumps(k)} = {toml(v)}" for k, v in value.items()) + "}"
    return json.dumps(value)


def strict(schema):
    """The schema as OpenAI's structured outputs take it: every property
    required and no others, so an optional one becomes nullable."""
    if schema.get("type") == "array":
        return {**schema, "items": strict(schema["items"])}
    if schema.get("type") != "object":
        return schema
    required = schema.get("required", [])
    properties = {
        k: strict(v) if k in required else {"anyOf": [strict(v), {"type": "null"}]}
        for k, v in schema["properties"].items()
    }
    return {**schema, "properties": properties, "required": list(properties), "additionalProperties": False}


def drop_nulls(value):
    """Undo strict(): an optional property left out comes back as null."""
    if isinstance(value, dict):
        return {k: drop_nulls(v) for k, v in value.items() if v is not None}
    if isinstance(value, list):
        return [drop_nulls(v) for v in value]
    return value


def antigravity_session(agent, phase, prompt, cwd, out, schema, write, protect):
    """`agy` in print mode, inside sandbox-runtime (srt); `phases` holds each
    phase's srt settings."""
    spec = agent["phases"][phase]
    settings = json.loads(json.dumps(spec["sandbox"]))
    fs = settings["filesystem"]
    if spec["write"]:
        fs["allowWrite"] += [str(cwd), *write]
    fs["denyWrite"] += protect
    settings_file, schema_file = out / f"{phase}-sandbox.json", out / f"{phase}-schema.json"
    settings_file.write_text(json.dumps(settings))
    schema_file.write_text(json.dumps(schema))
    Path(agent["sandboxTmp"]).mkdir(parents=True, exist_ok=True)
    cmd = [
        agent["sandboxExe"], "-s", str(settings_file), "--",
        agent["exe"],
        *model_args(agent),
        "--output-format", "stream-json",
        "--json-schema", str(schema_file),
        # agy's own sandbox and prompts are off: srt is the boundary, and
        # two Seatbelt sandboxes don't nest.
        "--dangerously-skip-permissions",
        # Print mode takes the prompt as the flag's value, not on stdin.
        f"--print={prompt}",
    ]
    env = {
        # The user's own sign-in, kept in a file under ~/.gemini: a daemon
        # user has no login keychain to hold it.
        "AGY_CLI_FORCE_FILE_TOKEN_STORAGE": "true",
        # agy runs commands in an interactive shell, whose /etc/bashrc
        # (nix-darwin's) would otherwise replace PATH with the system's.
        "__NIX_DARWIN_SET_ENVIRONMENT_DONE": "1",
        # The TMPDIR srt gives the sandbox, in place of /tmp/claude.
        "CLAUDE_CODE_TMPDIR": agent["sandboxTmp"],
    }

    def read(transcript):
        result = {}
        for line in transcript.read_text().splitlines():
            try:
                event = json.loads(line)
            except ValueError:
                continue
            if event.get("event") == "result":
                result = event.get("result") or {}
        return result.get("structured_output"), result.get("error") or result.get("status")

    return cmd, env, "", read


SESSIONS = {"claude": claude_session, "codex": codex_session, "antigravity": antigravity_session}
