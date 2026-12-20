import base64
import shutil
import subprocess
import threading
from pathlib import Path
from github_api import BRANCH_PREFIX, CFG, bot


def git(*args, cwd, token=None, check=True, timeout=None):
    """Keep the installation token out of command arguments and persistent Git configuration."""
    env = {
        "HOME": CFG["home"],
        "PATH": CFG["path"],
        "GIT_TERMINAL_PROMPT": "0",
        "GIT_EDITOR": "true",
        "GIT_CONFIG_GLOBAL": "/dev/null",
        "GIT_CONFIG_SYSTEM": "/dev/null",
    }
    if token:
        basic = base64.b64encode(f"x-access-token:{token}".encode()).decode()
        env.update(
            GIT_CONFIG_COUNT="1",
            GIT_CONFIG_KEY_0="http.https://github.com/.extraheader",
            GIT_CONFIG_VALUE_0=f"AUTHORIZATION: basic {basic}",
        )
    # The dispatcher holds credentials. Never execute hooks or helpers supplied
    # by an agent-writable clone.
    safe = [
        "-c", "core.hooksPath=/dev/null",
        "-c", "core.fsmonitor=false",
        "-c", "core.sshCommand=false",
        "-c", "credential.helper=",
    ]
    r = subprocess.run([CFG["git"], *safe, *args], cwd=cwd, env=env, capture_output=True, text=True, timeout=timeout)
    if check and r.returncode:
        raise RuntimeError(f"git {' '.join(args)}: {r.stderr.strip()}")
    return r


def rev(ref, cwd):
    r = git("rev-parse", "--verify", "--quiet", f"{ref}^{{commit}}", cwd=cwd, check=False)
    return r.stdout.strip() or None


REPO_LOCKS = {}
REPO_LOCKS_LOCK = threading.Lock()


class Repo:
    """<reposDir>/<owner>/<name>/: `.bare` (the clone), `main` (a detached
    checkout kept at the default branch's tip, for reference) and one
    worktree per issue or PR the agent works on."""

    def __init__(self, full):
        self.full = full
        self.dir = Path(CFG["reposDir"]) / full
        self.bare = self.dir / ".bare"
        self.main = self.dir / "main"
        with REPO_LOCKS_LOCK:
            self.lock = REPO_LOCKS.setdefault(full, threading.Lock())

    def worktree(self, kind, number):
        return self.dir / f"{kind}-{number}"

    def sync(self, token, default_branch):
        """Clone if new, fetch, and move `main` to the default branch's tip.
        False if the repository has no commits yet. Call with self.lock held."""
        if not self.bare.exists():
            self.dir.mkdir(parents=True, exist_ok=True)
            git("clone", "--bare", "--quiet", f"https://github.com/{self.full}.git", str(self.bare), cwd=self.dir, token=token)
            # A bare clone maps branches straight to refs/heads; worktrees want
            # remote-tracking refs, and their reflog lets a rebase find the
            # fork point after a base branch is force-pushed.
            git("config", "remote.origin.fetch", "+refs/heads/*:refs/remotes/origin/*", cwd=self.bare)
            git("config", "core.logAllRefUpdates", "always", cwd=self.bare)
        identity = bot(token)
        git("config", "user.name", identity["name"], cwd=self.bare)
        git("config", "user.email", identity["email"], cwd=self.bare)
        git("fetch", "--quiet", "--prune", "origin", cwd=self.bare, token=token)
        if not rev(f"origin/{default_branch}", self.bare):
            return False  # an empty repository: nothing to check out yet
        if (self.main / ".git").exists():
            git("checkout", "--quiet", "--force", "--detach", f"origin/{default_branch}", cwd=self.main)
        else:
            git("worktree", "add", "--quiet", "--detach", str(self.main), f"origin/{default_branch}", cwd=self.bare)
        return True

    def remove(self, path):
        """Call with self.lock held."""
        git("worktree", "remove", "--force", str(path), cwd=self.bare, check=False)
        shutil.rmtree(path, ignore_errors=True)
        git("worktree", "prune", cwd=self.bare, check=False)


ITEM_LOCKS = {}


def item_lock(repo, number):
    with REPO_LOCKS_LOCK:
        return ITEM_LOCKS.setdefault((repo, number), threading.Lock())


def agent_branch_issue(pr, repo):
    """The issue number an agent PR is for, or None for anyone else's PR."""
    head = pr["head"]
    if head.get("repo") and head["repo"]["full_name"] == repo and head["ref"].startswith(BRANCH_PREFIX):
        rest = head["ref"][len(BRANCH_PREFIX):]
        if rest.isdigit():
            return int(rest)
    return None
