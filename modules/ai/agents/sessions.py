"""Translate the selected agent's Nix settings into a noninteractive session."""

import json
import os
import subprocess
import tempfile
from pathlib import Path
from typing import Callable, NamedTuple


def session(agent, phase, prompt, cwd, out, schema, write, protect):
    """One `phase` session of `agent` in `cwd`, files it needs going to
    `out`. A phase that may write also gets the `write` paths; the `protect`
    paths stay read-only in every phase, whatever else allows them.

    Returns (cmd, env, stdin, read). Add env to the authenticated environment.
    read(transcript) returns the structured output or None."""
    return PROVIDERS[agent["name"]].session(agent, phase, prompt, Path(cwd), out, schema, write, protect)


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

    def read(transcript):
        result = None
        for line in transcript.read_text().splitlines():
            try:
                event = json.loads(line)
            except ValueError:
                continue
            if isinstance(event, dict) and event.get("type") == "result":
                result = event
        return (result or {}).get("structured_output")

    return cmd, {}, prompt, read


class AuthError(RuntimeError):
    pass


def claude_env(agent):
    # Terminal wrapping can introduce whitespace inside the token.
    token = "".join(Path(agent["credentialFile"]).read_text().split())
    if not token:
        raise AuthError("Empty Claude token")
    return {"CLAUDE_CODE_OAUTH_TOKEN": token}


def codex_env(agent):
    home = Path(agent["stateDir"])
    auth = home / "auth.json"
    if not auth.exists():
        home.mkdir(mode=0o700, exist_ok=True)
        seed = Path(agent["credentialFile"]).read_text()
        if not isinstance(json.loads(seed), dict):
            raise AuthError("Invalid Codex credentials")
        # Concurrent workers must never replace a login Codex has refreshed.
        with tempfile.NamedTemporaryFile(dir=home, mode="w") as tmp:
            tmp.write(seed)
            tmp.flush()
            try:
                os.link(tmp.name, auth)
            except FileExistsError:
                pass
    return {"CODEX_HOME": str(home)}


def antigravity_env(agent):
    # launchd's service account has no login keychain.
    return {"AGY_CLI_FORCE_FILE_TOKEN_STORAGE": "true"}


def authenticate(name, exe, env, agent=None, login=False):
    provider = PROVIDERS[name]
    try:
        if agent is not None:
            env = {**env, **provider.prepare(agent)}
        if login:
            if not provider.login:
                raise AuthError("Rotate the Claude setup-token in agenix and redeploy.")
            if subprocess.run([exe, *provider.login], env=env, cwd=env["HOME"]).returncode:
                raise AuthError(f"{name} login failed")
        if provider.status:
            status = subprocess.run([exe, *provider.status], env=env, cwd=env["HOME"], timeout=20,
                                    stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            if status.returncode:
                raise AuthError(f"{name} login unavailable")
    except (OSError, ValueError, subprocess.TimeoutExpired):
        raise AuthError(f"Could not check {name} credentials") from None
    return env


def codex_session(agent, phase, prompt, cwd, out, schema, write, protect):
    """`codex exec`; `phases` holds each phase's permission profile."""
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
            return drop_nulls(json.loads(last.read_text()))
        except (OSError, ValueError):
            return None

    return cmd, {}, prompt, read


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
    guard = []
    if spec["write"]:
        # Linux srt cannot allow individual sockets. Only relax its blanket
        # block when the trusted Landlock launcher runs before the agent.
        sockets = spec.get("unixSockets", [])
        if phase != "implementer" or len(sockets) != 2 or not os.path.isabs(spec.get("socketGuard", "")):
            raise ValueError("Invalid implementer socket policy")
        guard = [spec["socketGuard"], *sockets]
        fs["allowWrite"] += [str(cwd), *write]
    settings.setdefault("network", {})["allowAllUnixSockets"] = bool(guard)
    fs["denyWrite"] += protect
    settings_file, schema_file = out / f"{phase}-sandbox.json", out / f"{phase}-schema.json"
    settings_file.write_text(json.dumps(settings))
    schema_file.write_text(json.dumps(schema))
    Path(agent["sandboxTmp"]).mkdir(parents=True, exist_ok=True)
    cmd = [
        agent["sandboxExe"], "-s", str(settings_file), "--",
        *guard,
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
        # agy runs commands in an interactive shell, whose /etc/bashrc
        # (nix-darwin's) would otherwise replace PATH with the system's.
        "__NIX_DARWIN_SET_ENVIRONMENT_DONE": "1",
        "CLAUDE_CODE_TMPDIR": agent["sandboxTmp"],
    }

    if phase == "coordinator":
        env["XDG_CACHE_HOME"] = agent["sandboxTmp"]

    def read(transcript):
        result = {}
        for line in transcript.read_text().splitlines():
            try:
                event = json.loads(line)
            except ValueError:
                continue
            if isinstance(event, dict) and event.get("event") == "result":
                result = event["result"] if isinstance(event.get("result"), dict) else {}
        return result.get("structured_output") if not result.get("error") else None

    return cmd, env, "", read


class Provider(NamedTuple):
    session: Callable
    prepare: Callable
    status: list
    login: list


PROVIDERS = {
    "claude": Provider(claude_session, claude_env, [], []),
    "codex": Provider(codex_session, codex_env, ["login", "status"], ["login", "--device-auth"]),
    "antigravity": Provider(antigravity_session, antigravity_env, ["login", "--status"], ["login", "--no-browser"]),
}
