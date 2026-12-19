import re
import shutil
import time
import traceback
import urllib.parse
from pathlib import Path
from github_api import CFG, LABEL, TOKENS, app_jwt, get, get_all, labels_of, log
from agent_git import Repo, item_lock


def refresh(queue, repo_full, installation, branch):
    """Refresh the reference checkout and queue PRs that now conflict."""
    try:
        token = TOKENS.get(installation)
        default = get(f"/repos/{repo_full}", token)["default_branch"]
        repo = Repo(repo_full)
        if branch == default and repo.bare.exists():
            with repo.lock:
                repo.sync(token, default)
        prs = get_all(f"/repos/{repo_full}/pulls?state=open&base={urllib.parse.quote(branch)}", token)
        for pr in prs:
            if LABEL not in labels_of(pr):
                continue
            # GitHub works mergeability out in the background after a push.
            for _ in range(12):
                mergeable = get(f"/repos/{repo_full}/pulls/{pr['number']}", token)["mergeable"]
                if mergeable is not None:
                    break
                time.sleep(10)
            if mergeable is False:
                queue.put(repo_full, installation, pr["number"], rebase=True)
    except Exception:
        log(f"refresh {repo_full}: {traceback.format_exc()}")


def reconcile(queue):
    """Recover missed deliveries and prune stale worktrees after a complete listing."""
    seen = set()
    complete = True  # every repo listed: only then is a missing one gone
    for inst in get_all("/app/installations", app_jwt()):
        try:
            token = TOKENS.get(inst["id"])
            for meta in get_all("/installation/repositories", token, key="repositories"):
                full = meta["full_name"]
                seen.add(full)
                if meta["archived"]:
                    continue
                items = get_all(f"/repos/{full}/issues?state=open&labels={urllib.parse.quote(LABEL)}", token)
                for item in items:
                    queue.put(full, inst["id"], item["number"])
                prune_state(full, {i["number"] for i in items})
                repo = Repo(full)
                if not repo.bare.exists():
                    continue
                keep = {f"{'pr' if 'pull_request' in i else 'issue'}-{i['number']}" for i in items}
                with repo.lock:
                    repo.sync(token, meta["default_branch"])
                    for path in repo.dir.iterdir():
                        m = re.fullmatch(r"(?:issue|pr)-(\d+)", path.name)
                        if not m or path.name in keep:
                            continue
                        lock = item_lock(full, int(m.group(1)))
                        if lock.acquire(blocking=False):
                            try:
                                repo.remove(path)
                            finally:
                                lock.release()
        except Exception:
            complete = False
            log(f"reconcile installation {inst['id']}: {traceback.format_exc()}")
    if complete:
        prune_repos(seen)


def prune_state(full, keep):
    """Remove logs for inactive items while leaving running jobs to clean up."""
    root = Path(CFG["stateDir"]) / full
    if not root.is_dir():
        return
    for path in root.iterdir():
        if not path.name.isdigit() or int(path.name) in keep:
            continue
        lock = item_lock(full, int(path.name))
        if lock.acquire(blocking=False):
            try:
                shutil.rmtree(path, ignore_errors=True)
            finally:
                lock.release()


def prune_repos(seen):
    """Delete the clone and run logs of every repo not in `seen`."""
    for base in (Path(CFG["reposDir"]), Path(CFG["stateDir"])):
        if not base.is_dir():
            continue
        for owner in base.iterdir():
            if not owner.is_dir():
                continue
            for path in owner.iterdir():
                full = f"{owner.name}/{path.name}"
                # Recently touched: a repo installed after the listing above
                # may be cloning or working right now.
                if full in seen or time.time() - path.stat().st_mtime < 86400:
                    continue
                log(f"{full}: no longer installed, deleting {path}")
                with Repo(full).lock:
                    shutil.rmtree(path, ignore_errors=True)
            if not any(owner.iterdir()):
                owner.rmdir()


def reconcile_loop(queue):
    while True:
        try:
            reconcile(queue)
        except Exception:
            log(f"reconcile: {traceback.format_exc()}")
        time.sleep(3600)
