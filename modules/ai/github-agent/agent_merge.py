import re
import time
import urllib.parse
from github_api import CFG, LABEL, MARKER, TOKENS, api, comment, get, get_all, labels_of, log, trusted
from agent_git import agent_branch_issue, item_lock


def squash_title(repo_full, base, pr, token):
    """Follow the base branch's convention for PR numbers in squash titles."""
    commits = get(f"/repos/{repo_full}/commits?sha={urllib.parse.quote(base)}&per_page=20", token)
    firsts = [c["commit"]["message"].split("\n", 1)[0] for c in commits if len(c["parents"]) < 2]
    suffixed = sum(bool(re.search(r"\(#\d+\)$", f)) for f in firsts)
    title = re.sub(r"\s*\(#\d+\)$", "", pr["title"])
    return f"{title} (#{pr['number']})" if not firsts or 2 * suffixed > len(firsts) else title


def approved_head(pr, approved_sha):
    """Match the reviewed SHA exactly. Commit timestamps are author-controlled."""
    head = pr["head"]["sha"]
    if head == approved_sha:
        return head
    raise RuntimeError("it changed after the approval; approve the latest commit")


RUN_PASSED = {"success", "skipped", "neutral"}


def runs_passed(repo_full, installation, sha, hours=24, active=None):
    """Return None on success or a failure reason. Only the latest run per workflow and event counts."""
    deadline = time.time() + hours * 3600
    required = CFG["requiredWorkflows"].get(repo_full)
    # An explicit empty list opts a repository out of requiring CI.
    # Unlisted repositories still need at least one successful run.
    while True:
        try:
            if active and not active():
                return "the pull request is no longer active"
            runs = get_all(f"/repos/{repo_full}/actions/runs?head_sha={sha}", TOKENS.get(installation), key="workflow_runs")
        except Exception as e:
            if time.time() > deadline:
                return f"couldn't poll checks within {hours} hours: {e}"
            log(f"{repo_full} {sha[:7]}: transient error polling runs: {e}")
            time.sleep(60)
            continue
        latest = {}
        for r in runs:
            k = (r["workflow_id"], r["event"])
            if k not in latest or r["id"] > latest[k]["id"]:
                latest[k] = r
        missing = set(required or []) - {f"{r['event']}:{r['name']}" for r in latest.values() if r["conclusion"] == "success"}
        if all(r["status"] == "completed" for r in latest.values()):
            failed = [f"{r['name']} ({r['conclusion']}): {r['html_url']}" for r in latest.values() if r["conclusion"] not in RUN_PASSED]
            if failed:
                return "\n".join(failed)
            if not missing and (required == [] or any(r["conclusion"] == "success" for r in latest.values())):
                return None
        if time.time() > deadline:
            return f"missing successful workflows: {', '.join(sorted(missing))}" if missing else f"CI did not report completed runs within {hours} hours"
        time.sleep(60)


def mergeable(pr, sha):
    return pr["state"] == "open" and not pr.get("draft") and LABEL in labels_of(pr) and pr["head"]["sha"] == sha


def still_approved(reviews, reviewer, sha, review_id):
    # Reviews are returned in chronological order. Comments do not revoke a vote.
    votes = {}
    for review in reviews:
        user = review["user"]["login"]
        if review["state"] in {"APPROVED", "CHANGES_REQUESTED", "DISMISSED"} and trusted(user, review.get("author_association")):
            votes[user] = review
    vote = votes.get(reviewer)
    if not vote or vote["id"] != review_id or vote["state"] != "APPROVED" or vote["commit_id"] != sha:
        return False
    return all(r["state"] != "CHANGES_REQUESTED" for r in votes.values())


def merge(repo_full, installation, number, approved_sha, reviewer, review_id, cancelled=None):
    """Wait for CI, then revalidate the approval before merging the reviewed commit."""
    def stopped():
        return cancelled is not None and cancelled.is_set()

    token = TOKENS.get(installation)
    pr = get(f"/repos/{repo_full}/pulls/{number}", token)
    issue = agent_branch_issue(pr, repo_full)
    try:
        sha = approved_head(pr, approved_sha)

        # CI can take hours. Keep the item lock free for new pushes while waiting.
        def active():
            return not stopped() and mergeable(get(f"/repos/{repo_full}/pulls/{number}", TOKENS.get(installation)), sha)

        if failed := runs_passed(repo_full, installation, sha, active=active):
            if not active():
                return
            raise RuntimeError(f"not everything passed:\n\n{failed}")
    except Exception as e:
        comment(repo_full, number, TOKENS.get(installation), f"@{reviewer} I couldn't merge this: {e}{MARKER}")
        return
    with item_lock(repo_full, issue if issue is not None else number):
        token = TOKENS.get(installation)
        pr = get(f"/repos/{repo_full}/pulls/{number}", token)
        if stopped() or not mergeable(pr, sha):
            return
        reviews = get_all(f"/repos/{repo_full}/pulls/{number}/reviews", token)
        if not still_approved(reviews, reviewer, sha, review_id):
            return
        try:
            title = squash_title(repo_full, pr["base"]["ref"], pr, token)
            if stopped():
                return
            api("PUT", f"/repos/{repo_full}/pulls/{number}/merge", token, {
                "merge_method": "squash",
                "sha": sha,
                "commit_title": title,
                "commit_message": "",
            })
        except RuntimeError as e:
            comment(repo_full, number, token, f"@{reviewer} I couldn't merge this: {e}{MARKER}")
            return
        if issue is not None:
            try:
                api("DELETE", f"/repos/{repo_full}/git/refs/heads/{urllib.parse.quote(pr['head']['ref'])}", token)
            except RuntimeError:
                pass  # already gone (the repo deletes merged branches)
