import os
import pwd
import signal
import subprocess
import tempfile
from pathlib import Path
import agent_sessions
from github_api import CFG
from agent_git import git


def environment(login=False):
    cache = f"{CFG['home']}/.cache"
    env = {
        "HOME": CFG["home"],
        "PATH": CFG["path"],
        # Redirect caches into the sandbox's writable directory.
        "XDG_CACHE_HOME": cache,
        "CARGO_HOME": f"{cache}/cargo",
        "GOPATH": f"{cache}/go",
        "GOCACHE": f"{cache}/go-build",
        "npm_config_cache": f"{cache}/npm",
        # Lets a repo's dev shell skip what can't work here, like installing
        # git hooks into the clone the sandbox keeps read-only.
        "GITHUB_AGENT": "1",
        "LANG": "en_US.UTF-8",
        "SHELL": CFG["shell"],
        "NIX_SSL_CERT_FILE": CFG["caFile"],
        "SSL_CERT_FILE": CFG["caFile"],
    }
    agent = CFG["agent"]
    return agent_sessions.authenticate(agent["name"], agent["exe"], env, agent, login)


def auth_command(args):
    if pwd.getpwuid(os.getuid()).pw_name != CFG["user"]:
        raise SystemExit(f"Run as {CFG['user']}")
    if args not in (["status"], ["login"], ["check"]):
        raise SystemExit("Usage: github-agent-auth status|login|check")
    os.umask(0o077)
    name = CFG["agent"]["name"]
    try:
        if args == ["check"]:
            print("Setting up temporary Git repository...", flush=True)
            with tempfile.TemporaryDirectory(dir=CFG["home"]) as tmp:
                out = Path(tmp)
                cwd = out / "work"
                cwd.mkdir()
                check_git("init", "--quiet", "--separate-git-dir", str(out / ".bare"), cwd=cwd)
                git_dir = check_git("rev-parse", "--absolute-git-dir", cwd=cwd)
                print("Checking credentials...", flush=True)
                schema = {"type": "object", "properties": {"ok": {"type": "boolean"}}, "required": ["ok"]}
                run_agent("coordinator", "Use no tools. Return ok set to true.", cwd, out, schema, probe_git_dir=git_dir)
            print(f"{name} sandbox check passed")
        else:
            environment(login=args == ["login"])
            print(f"{name} credentials available. Use check to verify model access.")
    except RuntimeError as err:
        raise SystemExit(str(err)) from None


def check_git(*args, cwd):
    try:
        return git(*args, cwd=cwd, timeout=10).stdout.strip()
    except subprocess.TimeoutExpired:
        raise RuntimeError(f"Git {args[0]} timed out after 10s") from None
    except (RuntimeError, OSError, UnicodeError):
        raise RuntimeError(f"Git {args[0]} failed") from None


def diagnostic(*paths):
    # Provider output can contain prompts and credentials. Only emit fixed labels.
    categories = {
        "sandbox or filesystem permissions": (b"operation not permitted", b"permission denied", b"eacces", b"eperm", b"sandbox-exec:"),
        "TLS certificate verification": (b"x509:", b"certificate verify failed", b"unknown authority"),
        "network or proxy": (b"connection refused", b"no such host", b"proxyconnect", b"i/o timeout", b"econnrefused", b"proxy error", b"network is unreachable", b"dial tcp"),
        "authentication": (b"unauthorized", b"unauthenticated", b"invalid_grant", b"login required", b"http 401", b"401 unauthorized"),
        "quota or rate limit": (b"rate limit", b"resource_exhausted", b"quota exceeded", b"too many requests", b"http 429"),
        "model access": (b"model not found", b"model unavailable", b"permission_denied", b"forbidden"),
    }
    for path in paths:
        with path.open("rb") as stream:
            stream.seek(max(0, path.stat().st_size - 65536))
            tail = stream.read(65536).lower()
        for label, markers in categories.items():
            if any(marker in tail for marker in markers):
                return label
    return "unclassified"


def probe(cmd, data, **kwargs):
    def interrupt(signum, frame):
        raise KeyboardInterrupt

    previous = {sig: signal.signal(sig, interrupt) for sig in (signal.SIGTERM, signal.SIGHUP)}
    try:
        with subprocess.Popen(cmd, stdin=subprocess.PIPE, start_new_session=True, **kwargs) as child:
            try:
                child.communicate(data, timeout=90)
            except BaseException:
                # The sandbox launcher can leave the model process behind.
                try:
                    os.killpg(child.pid, signal.SIGKILL)
                except ProcessLookupError:
                    pass
                raise
            return child.returncode
    finally:
        for sig, handler in previous.items():
            signal.signal(sig, handler)


def run_agent(phase, prompt, cwd, out, schema, *, probe_git_dir=None):
    checking = probe_git_dir is not None
    env = environment()
    if checking:
        print("Preparing coordinator sandbox...", flush=True)
    transcript = out / f"{phase}.jsonl"
    # Allow commits to the bare clone but protect the hooks and configuration
    # used by the credentialed dispatcher.
    bare = Path(cwd).parent / ".bare"
    cmd, agent_env, stdin, read = agent_sessions.session(
        CFG["agent"], phase, prompt, cwd, out, schema,
        write=[str(bare), probe_git_dir if checking else git("rev-parse", "--absolute-git-dir", cwd=cwd).stdout.strip()],
        protect=[str(bare / "config"), str(bare / "hooks")],
    )
    errors = out / f"{phase}.stderr"
    with open(transcript, "w") as stdout, open(errors, "w") as stderr:
        options = dict(text=True, cwd=cwd, env={**env, **agent_env}, stdout=stdout, stderr=stderr)
        try:
            if checking:
                print("Running sandboxed model probe (90s limit)...", flush=True)
                rc = probe(cmd, stdin, **options)
            else:
                rc = subprocess.run(cmd, input=stdin, timeout=CFG["timeoutMinutes"] * 60, **options).returncode
        except subprocess.TimeoutExpired:
            if checking:
                raise RuntimeError(f"Model probe timed out after 90s ({diagnostic(errors, transcript)})") from None
            raise RuntimeError(f"{phase} timed out after {CFG['timeoutMinutes']} min") from None
        except KeyboardInterrupt:
            if checking:
                raise RuntimeError("Model probe interrupted") from None
            raise
        except OSError:
            if checking:
                raise RuntimeError("Sandbox launch failed") from None
            raise
    try:
        result = read(transcript)
    except (ValueError, OSError):
        if not checking:
            raise
        result = None
    if checking and (rc or not isinstance(result, dict) or result.get("ok") is not True):
        reason = f"exit {rc}" if rc else "unexpected structured response"
        raise RuntimeError(f"Model probe failed ({reason}, {diagnostic(errors, transcript)})")
    if rc or not isinstance(result, dict):
        raise RuntimeError(f"{CFG['agent']['name']} {phase} failed (exit {rc}). Check the provider login, model and sandbox on the host.")
    return result


REPLIES = {
    "type": "array",
    "items": {
        "type": "object",
        "properties": {"comment_id": {"type": "integer"}, "body": {"type": "string"}},
        "required": ["comment_id", "body"],
    },
}

COORDINATOR_SCHEMA = {
    "type": "object",
    "properties": {
        "decision": {"type": "string", "enum": ["ask", "implement", "skip"]},
        "comment": {"type": "string"},
        "replies": REPLIES,
    },
    "required": ["decision", "comment"],
}

IMPLEMENTER_SCHEMA = {
    "type": "object",
    "properties": {
        "status": {"type": "string", "enum": ["done", "blocked"]},
        "title": {"type": "string"},
        "body": {"type": "string"},
        "summary": {"type": "string"},
        "replies": REPLIES,
        "steps": {
            "type": "array",
            "items": {
                "type": "object",
                "properties": {"commit": {"type": "string"}, "items": {"type": "array", "items": {"type": "integer"}}},
                "required": ["commit", "items"],
            },
        },
        "decisions": {
            "type": "array",
            "items": {
                "type": "object",
                "properties": {"decision": {"type": "string"}, "why": {"type": "string"}},
                "required": ["decision", "why"],
            },
        },
        "replaced": {
            "type": "array",
            "items": {
                "type": "object",
                "properties": {"item": {"type": "integer"}, "by": {"type": "string"}, "why": {"type": "string"}},
                "required": ["item", "by", "why"],
            },
        },
    },
    "required": ["status", "summary"],
}
