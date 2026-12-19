import subprocess
from pathlib import Path
import agent_sessions
from github_api import CFG
from agent_git import git


def run_agent(phase, prompt, cwd, out, schema):
    """Run one phase and save its event stream for github-agent-watch. Raise if no structured result is available."""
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
    transcript = out / f"{phase}.jsonl"
    # Allow commits to the bare clone but protect the hooks and configuration
    # used by the credentialed dispatcher.
    bare = Path(cwd).parent / ".bare"
    cmd, agent_env, stdin, read = agent_sessions.session(
        CFG["agent"], phase, prompt, cwd, out, schema,
        write=[str(bare), git("rev-parse", "--absolute-git-dir", cwd=cwd).stdout.strip()],
        protect=[str(bare / "config"), str(bare / "hooks")],
    )
    with open(transcript, "w") as stdout, open(out / f"{phase}.stderr", "w") as stderr:
        try:
            rc = subprocess.run(
                cmd, input=stdin, text=True, cwd=cwd, env={**env, **agent_env}, stdout=stdout, stderr=stderr,
                timeout=CFG["timeoutMinutes"] * 60,
            ).returncode
        except subprocess.TimeoutExpired:
            raise RuntimeError(f"{phase} timed out after {CFG['timeoutMinutes']} min") from None
    result, why = read(transcript)
    if rc or result is None:
        raise RuntimeError(f"{phase} exited {rc} ({why}) without a result")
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
