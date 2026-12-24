"""Dispatch labelled GitHub work using the JSON configuration passed on the command line."""

import hashlib
import hmac
import json
import os
import shutil
import sys
import threading
import time
import traceback
import urllib.parse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from github_api import (
    API, BASE_MARKER, BOT, BRANCH_PREFIX, CFG, LABEL, MARKER, NEEDS_INFO, PLAN_APPROVED,
    RUN_LINK, TOKENS, TRUSTED_ASSOCIATIONS, api, app_jwt, bot, comment, get, get_all,
    labels_of, log, trusted,
)
from agent_sessions import AuthError
from agent_git import Repo, agent_branch_issue, git, item_lock, rev
from agent_execution import COORDINATOR_SCHEMA, IMPLEMENTER_SCHEMA, auth_command, run_agent
from agent_publish import checklist, checklist_text, feedback, normalize, publish, set_needs_info
from agent_merge import merge
from agent_queue import Queue
from agent_reconcile import reconcile_loop, refresh


def write_state(path, state):
    """Write state.json atomically so a mid-write crash can't truncate it."""
    tmp = path.with_name(f".{path.name}.{threading.get_ident()}.tmp")
    tmp.write_text(json.dumps(state))
    os.replace(tmp, path)


def related(repo, number, issue, me, token):
    """Return planning context and the blocker states used to detect changes."""
    def ref(i):
        other = i["repository_url"].removeprefix(f"{API}/repos/")
        return f"{'' if other == repo else other}#{i['number']} {i['title']} ({i['state']})"

    out = []
    if labels := sorted(labels_of(issue) - {LABEL, NEEDS_INFO, PLAN_APPROVED}):
        out.append(f"Labels: {', '.join(labels)}")
    if ms := issue.get("milestone"):
        out.append(f"Milestone: {ms['title']}" + (f" (due {ms['due_on'][:10]})" if ms.get("due_on") else "") + (f": {ms['description']}" if ms.get("description") else ""))
    if issue.get("parent_issue_url"):
        p = get(issue["parent_issue_url"], token)
        out.append(f"Parent: {ref(p)}")
        if p["user"]["login"] == me or trusted(p["user"]["login"], p.get("author_association")):
            out.append(f"\n{p.get('body') or ''}\n")
    if (issue.get("sub_issues_summary") or {}).get("total"):
        out.append("Sub-issues:\n" + "\n".join(f"- {ref(s)}" for s in get_all(f"/repos/{repo}/issues/{number}/sub_issues", token)))
    blockers = []
    if (issue.get("issue_dependencies_summary") or {}).get("total_blocked_by"):
        blockers = get_all(f"/repos/{repo}/issues/{number}/dependencies/blocked_by", token)
        out.append("Blocked by:\n" + "\n".join(f"- {ref(b)}" for b in blockers))
    text = "\n## Where this issue sits\n\n" + "\n".join(out) + "\n" if out else ""
    return text, sorted(f"{b['repository_url']}#{b['number']} {b['state']}" for b in blockers)


def failed_run_logs(repo, texts, token):
    """Include failed job logs because agent sessions cannot reach GitHub."""
    out = []
    runs = sorted({run for r, run in RUN_LINK.findall("\n".join(texts)) if r == repo})
    for run in runs:
        try:
            jobs = get_all(f"/repos/{repo}/actions/runs/{run}/jobs", token, key="jobs")
            for job in jobs:
                if job["conclusion"] != "failure":
                    continue
                text, _ = api("GET", f"/repos/{repo}/actions/jobs/{job['id']}/logs", token, raw=True)
                tail = "\n".join(text.splitlines()[-300:])
                out.append(f"\n## Failed job {job['name']} of run {run}\n\n```\n{tail}\n```\n")
        except RuntimeError as e:
            out.append(f"\n## Run {run}\n\n(couldn't fetch its logs: {e})\n")
    return "".join(out)


class Thread:
    """Build agent context from trusted feedback. Exclude the bot's replies from the change key to prevent loops."""

    def __init__(self, repo, token, me):
        self.repo, self.token, self.me = repo, token, me
        self.parts, self.hashed, self.texts = [], [], []
        self.issue = None
        self.inline = set()
        # Who the agent answers to: the last person with write access who
        # spoke on the thread.
        self.person = None

    def add(self, heading, user, association, body, when="", ref=""):
        """`ref` is shown but not hashed, so adding it changed no item's key."""
        body = body or ""
        if user == self.me:
            self.parts.append(f"\n### {heading}{ref} by you (the agent) {when}\n\n{body}\n")
        elif trusted(user, association):
            if association in TRUSTED_ASSOCIATIONS:
                self.person = user
            self.parts.append(f"\n### {heading}{ref} by {user} {when}\n\n{body}\n")
            self.hashed.append(f"{heading}\0{user}\0{body}")
            self.texts.append(body)

    def add_issue(self, number, heading):
        for c in get_all(f"/repos/{self.repo}/issues/{number}/comments", self.token):
            self.add(heading, c["user"]["login"], c["author_association"], c["body"], c["created_at"])

    def add_pr(self, number):
        self.add_issue(number, "PR comment")
        for r in get_all(f"/repos/{self.repo}/pulls/{number}/reviews", self.token):
            if r.get("body"):
                self.add(f"Review ({r['state']})", r["user"]["login"], r["author_association"], r["body"], r.get("submitted_at") or "")
        for c in get_all(f"/repos/{self.repo}/pulls/{number}/comments", self.token):
            line = c.get("line") or c.get("original_line")
            self.inline.add(c["id"])
            ref = f" (comment_id {c['id']}" + (f", replying to {c['in_reply_to_id']})" if c.get("in_reply_to_id") else ")")
            self.add(f"Inline comment on {c['path']} line {line}", c["user"]["login"], c["author_association"], c["body"], c["created_at"], ref)

    def set_issue(self, title, body):
        """The issue's title and body, always the key's first entry."""
        self.issue = f"{title}\0{normalize(body)}"

    @property
    def mention(self):
        return f"@{self.person} " if self.person else ""

    @property
    def key(self):
        return hashlib.sha256("\n\0\n".join([self.issue, *self.hashed] if self.issue else self.hashed).encode()).hexdigest()

    def text(self):
        return "".join(self.parts)


def run_job(repo_full, installation, number, force, rebase=False):
    token = TOKENS.get(installation)
    issue = get(f"/repos/{repo_full}/issues/{number}", token)
    if "pull_request" in issue:
        pr = get(f"/repos/{repo_full}/pulls/{number}", token)
        for_issue = agent_branch_issue(pr, repo_full)
        if for_issue is not None and for_issue != number:
            # Feedback on the agent's own PR is work on its issue.
            return run_job(repo_full, installation, for_issue, force, rebase)
    with item_lock(repo_full, number):
        # Re-fetch inside the lock so queued jobs don't act on a stale snapshot
        # or expired installation token.
        token = TOKENS.get(installation)
        issue = get(f"/repos/{repo_full}/issues/{number}", token)
        work(repo_full, installation, token, issue, force, rebase)


def work(repo_full, installation, token, issue, force, rebase=False):
    """Process a labelled item. A rebase request alone should only resolve conflicts."""
    number = issue["number"]
    repo = Repo(repo_full)
    meta = get(f"/repos/{repo_full}", token)
    is_pr = "pull_request" in issue
    kind = "pr" if is_pr else "issue"
    path = repo.worktree(kind, number)
    state_dir = Path(CFG["stateDir"]) / repo_full / str(number)
    if issue["state"] != "open" or LABEL not in labels_of(issue):
        cleanup(repo, path, state_dir)
        return

    state_dir.mkdir(parents=True, exist_ok=True)
    state_file = state_dir / "state.json"
    state = json.loads(state_file.read_text()) if state_file.exists() else {}

    me = bot(token)["login"]
    thread = Thread(repo_full, token, me)
    if issue.get("author_association") in TRUSTED_ASSOCIATIONS:
        thread.person = issue["user"]["login"]
    elif meta["owner"]["type"] == "User":
        thread.person = meta["owner"]["login"]
    # Labelling an issue vouches for its body, whoever wrote it.
    thread.parts.append(f"# {'PR' if is_pr else 'Issue'} #{number}: {issue['title']}\n\n{issue.get('body') or ''}\n")
    thread.set_issue(issue["title"], issue.get("body"))
    thread.texts.append(issue.get("body") or "")
    items = [] if is_pr else checklist(issue.get("body"))
    where, blockers = ("", []) if is_pr else related(repo_full, number, issue, me, token)
    if blockers:
        thread.hashed.append("blocked by\0" + "\n".join(blockers))

    agent_pr = None
    if is_pr:
        pr = get(f"/repos/{repo_full}/pulls/{number}", token)
        if not pr["head"].get("repo") or pr["head"]["repo"]["full_name"] != repo_full:
            if state.get("fork") != number:
                comment(repo_full, number, token, "I can't push to a fork's branch, so I'm leaving this PR alone." + MARKER)
                state["fork"] = number
                write_state(state_file, state)
            return
        branch, base = pr["head"]["ref"], pr["base"]["ref"]
        start = base
        thread.add_pr(number)
        feedback_on = number
    else:
        # A failed dependency update starts from the candidate branch but still
        # targets the default branch, so the fix and the pins land together.
        branch, base = f"{BRANCH_PREFIX}{number}", meta["default_branch"]
        start = base
        thread.add_issue(number, "Comment")
        owner = repo_full.split("/")[0]
        prs = get(f"/repos/{repo_full}/pulls?state=open&head={owner}:{urllib.parse.quote(branch)}", token)
        agent_pr = prs[0] if prs else None
        if agent_pr:
            thread.parts.append(f"\n## Your open PR for this issue: {agent_pr['html_url']}\n\n{agent_pr.get('body') or ''}\n")
            thread.add_pr(agent_pr["number"])
        feedback_on = agent_pr["number"] if agent_pr else number
        markers = BASE_MARKER.findall("\n".join(thread.texts))
        if markers:
            start = markers[-1]

    key = thread.key
    # Reuse an approved plan only while its thread is unchanged. Follow-ups
    # on an existing PR can proceed without a new plan.
    gated = not is_pr and not agent_pr
    approved = PLAN_APPROVED in labels_of(issue)
    saved = state.pop("plan", None)
    resumed = gated and approved and saved is not None and saved["key"] == key
    same = state.get("key") == key
    provider = CFG["agent"]["name"]
    waiting = same and state.get("status") == "auth" and state.get("provider") == provider
    retry = same and state.get("status") in {"running", "failed"} and state.get("provider") == provider
    if retry and not force and (state.get("attempts", 0) >= 4 or time.time() < state.get("retryAt", 0)):
        return
    unchanged = not force and not resumed and same and state.get("status") not in {"running", "failed", "auth"}
    if unchanged and not rebase:
        return
    rebase_only = unchanged
    log(f"{repo_full}#{number}: {issue['title']}")
    attempts = state.get("attempts", 0) + 1 if retry and not force else 1
    state.update(key=key, provider=provider, status="running", attempts=attempts, retryAt=time.time() + 3600 * 2 ** (attempts - 1))
    if not rebase_only and any(b.endswith(" open") for b in blockers):
        state["status"] = "blocked"
        write_state(state_file, state)
        return
    if resumed:
        state["plan"] = saved
    write_state(state_file, state)
    try:
        state["status"] = "completed"
        out = state_dir / time.strftime("%Y%m%d-%H%M%S")
        out.mkdir(exist_ok=True)
        context = out / "context.md"

        with repo.lock:
            if not repo.sync(token, meta["default_branch"]):
                state["status"] = "blocked"
                comment(repo_full, number, token, "The repository has no commits yet, so there's no branch to start from. Push a first commit and label this again." + MARKER)
                return
            if not rev(f"origin/{base}", repo.bare):
                base = meta["default_branch"]
            if not rev(f"origin/{start}", repo.bare):
                start = base
            repo.remove(path)
            remote = rev(f"origin/{branch}", repo.bare)
            git("worktree", "add", "--quiet", "--force", "-B", branch, str(path), f"origin/{branch}" if remote else f"origin/{start}", cwd=repo.bare)

        logs = failed_run_logs(repo_full, thread.texts, token)
        started = "" if start == base else f", started from {start} (its commits go into the PR too)"
        context.write_text(
            f"Repository: {repo_full} (default branch {meta['default_branch']})\n"
            f"Your branch: {branch}, for a PR into {base}{started}\n\n{thread.text()}{where}{checklist_text(items)}{logs}"
        )

        if rebase_only:
            decision = {"decision": "implement", "comment": f"Rebase onto origin/{base}, which changed and conflicts now. Change nothing else."}
        elif resumed:
            decision = saved["decision"]
        else:
            decision = run_agent(
                "coordinator",
                CFG["coordinatorPrompt"].replace("@CONTEXT_FILE@", str(context)),
                path, out, COORDINATOR_SCHEMA,
            )
        if decision["decision"] != "implement":
            text = decision["comment"] if decision["decision"] == "ask" else ""
            if not text:
                log(f"{repo_full}#{number}: skipped: {decision['comment']}")
            if text:
                state["status"] = "blocked"
            feedback(repo_full, feedback_on, token, text, decision.get("replies"), thread)
            set_needs_info(repo_full, number, token, decision["decision"] == "ask")
            return
        set_needs_info(repo_full, number, token, False)
        if gated and not approved:
            comment(repo_full, number, token, f"{thread.mention}**Plan**\n\n{decision['comment']}\n\nAdd the `{PLAN_APPROVED}` label to go ahead.{MARKER}")
            state["status"] = "blocked"
            state["plan"] = {"key": key, "decision": decision}
            return

        rebased = git("rebase", "--quiet", f"origin/{base}", cwd=path, check=False)
        rebase_note = ""
        if rebased.returncode:
            git("rebase", "--abort", cwd=path, check=False)
            rebase_note = (
                f"\n\n## Rebase needed\n\nYour branch conflicts with origin/{base}. Before anything else, run "
                f"`git rebase origin/{base}`, resolve the conflicts and `git rebase --continue` until done.\n"
            )
        per_comment = "".join(f"\n- On inline comment {r['comment_id']}: {r['body']}" for r in decision.get("replies") or [])
        plan = f"\n\n## The plan you agreed on\n\n{decision['comment']}\n{per_comment}\n{rebase_note}"
        with open(context, "a") as f:
            f.write(plan)
        if rebase_only and not rebased.returncode:
            # GitHub merges, git rebases: what conflicts for one can apply
            # cleanly for the other.
            result = {"status": "done", "summary": f"Rebased onto `{base}`."}
        else:
            result = run_agent(
                "implementer",
                CFG["implementerPrompt"].replace("@CONTEXT_FILE@", str(context)),
                path, out, IMPLEMENTER_SCHEMA,
            )
        if rebase_only:
            result.pop("title", None)
            result.pop("body", None)
        body, blocked = publish(repo, path, installation, issue, is_pr, branch, base, start, remote, feedback_on, result, thread, items)
        if blocked:
            state["status"] = "blocked"
        if body is not None:
            # Ignore our own checklist edits while preserving concurrent user edits.
            thread.set_issue(issue["title"], body)
            state["key"] = thread.key
    except AuthError as e:
        state["status"] = "auth"
        log(f"{repo_full}#{number}: {e}. Run github-agent-auth status as the service user.")
        if not waiting:
            comment(repo_full, feedback_on, TOKENS.get(installation), f"{thread.mention}Waiting for {provider} credentials on the host.{MARKER}")
    except Exception as e:
        state["status"] = "failed"
        log(traceback.format_exc())
        try:
            watch = f"github-agent-watch '{repo_full}#{number}'"
            comment(repo_full, feedback_on, TOKENS.get(installation), f"{thread.mention}I failed: {e}\n\nLogs: `{watch}`, `journalctl -u github-agent`{MARKER}")
        except Exception:
            log(traceback.format_exc())
    finally:
        if state["status"] == "completed":
            state.pop("plan", None)
        write_state(state_file, state)


def cleanup(repo, path, state_dir):
    """Discard worktrees and state so relabelling starts a fresh run."""
    if repo.bare.exists():
        with repo.lock:
            repo.remove(path)
    shutil.rmtree(state_dir, ignore_errors=True)


QUEUE = Queue(CFG["concurrency"], run_job)


# A quick unlabel/relabel between CI polls still cancels the old approval.
PENDING_MERGES = {}
MERGE_LOCK = threading.Lock()


def start_merge(repo, installation, number, review):
    key = (repo, number)
    cancelled = threading.Event()
    with MERGE_LOCK:
        previous = PENDING_MERGES.get(key)
        if previous:
            previous.set()
        PENDING_MERGES[key] = cancelled

    def wait_for_ci():
        try:
            merge(repo, installation, number, review["commit_id"], review["user"]["login"], review["id"], cancelled)
        finally:
            with MERGE_LOCK:
                if PENDING_MERGES.get(key) is cancelled:
                    del PENDING_MERGES[key]

    threading.Thread(target=wait_for_ci, daemon=True).start()


def route(event, p):
    """Use the webhook to locate work. Jobs refresh their state from GitHub."""
    repo = (p.get("repository") or {}).get("full_name")
    installation = (p.get("installation") or {}).get("id")
    if not repo or not installation:
        return 204
    action = p.get("action")
    sender = (p.get("sender") or {}).get("login")
    if event == "push":
        # Its own pushes count: its merges move base branches too.
        ref = p.get("ref") or ""
        if ref.startswith("refs/heads/") and not p.get("deleted"):
            threading.Thread(target=refresh, args=(QUEUE, repo, installation, ref.removeprefix("refs/heads/")), daemon=True).start()
            return 202
        return 204
    if sender == BOT.get("login"):
        return 204  # its own comments and labels
    item = p.get("issue") or p.get("pull_request")
    if not item:
        return 204
    if action in ("closed", "converted_to_draft") or (action == "unlabeled" and (p.get("label") or {}).get("name") == LABEL):
        with MERGE_LOCK:
            pending = PENDING_MERGES.get((repo, item["number"]))
            if pending:
                pending.set()
    review = p.get("review") or {}
    if event == "pull_request_review" and action == "submitted" and (review.get("state") or "").lower() == "approved":
        if LABEL in labels_of(item) and trusted(review["user"]["login"], review.get("author_association")):
            start_merge(repo, installation, item["number"], review)
            return 202
        return 204
    number = item["number"]
    added = (p.get("label") or {}).get("name") if action == "labeled" else None
    relabelled = added == LABEL
    if action in ("closed", "unlabeled") or relabelled or LABEL in labels_of(item):
        QUEUE.put(repo, installation, number, force=relabelled or added == PLAN_APPROVED)
        return 202
    return 204


WEBHOOK_SEM = threading.Semaphore(16)


class Handler(BaseHTTPRequestHandler):
    timeout = 15

    def reply(self, code):
        self.send_response(code)
        self.send_header("Content-Length", "0")
        self.end_headers()

    def do_POST(self):  # noqa: N802 (http.server's naming)
        if not WEBHOOK_SEM.acquire(blocking=False):
            return self.reply(503)
        try:
            length = self.headers.get("Content-Length", "")
            if not length.isdigit():
                return self.reply(400)
            if int(length) > 5 * 1024 * 1024:
                return self.reply(413)
            body = self.rfile.read(int(length))
            secret = Path(CFG["webhookSecretFile"]).read_text().strip().encode()
            expected = "sha256=" + hmac.new(secret, body, hashlib.sha256).hexdigest()
            if not hmac.compare_digest(self.headers.get("X-Hub-Signature-256", ""), expected):
                return self.reply(401)
            try:
                code = route(self.headers.get("X-GitHub-Event", ""), json.loads(body))
            except Exception:
                log(traceback.format_exc())
                code = 500
            self.reply(code)
        finally:
            WEBHOOK_SEM.release()

    def log_message(self, fmt, *args):
        log(f"webhook: {fmt % args}")


def main():
    if sys.argv[2:3] == ["auth"]:
        return auth_command(sys.argv[3:])
    # Put a name to the bot early, so route() can drop its own deliveries.
    for inst in get_all("/app/installations", app_jwt())[:1]:
        bot(TOKENS.get(inst["id"]))
    threading.Thread(target=reconcile_loop, args=(QUEUE,), daemon=True).start()
    ThreadingHTTPServer(("127.0.0.1", CFG["port"]), Handler).serve_forever()


if __name__ == "__main__":
    main()
