import urllib.parse
from github_api import CHECK, LABEL, MARKER, NEEDS_INFO, TOKENS, api, comment, get, log
from agent_git import git, rev


def feedback(repo, number, token, text, replies, thread):
    """Reply to inline comments in their own threads and post remaining feedback together."""
    rest = []
    for r in replies or []:
        try:
            if r["comment_id"] not in thread.inline:
                raise RuntimeError("not an inline comment on this PR")
            api("POST", f"/repos/{repo}/pulls/{number}/comments/{r['comment_id']}/replies", token, {"body": r["body"] + MARKER})
        except RuntimeError as e:
            log(f"{repo}#{number}: reply to {r['comment_id']}: {e}")
            rest.append(r["body"])
    text = "\n\n".join(t for t in [text.strip(), *rest] if t)
    if text:
        comment(repo, number, token, thread.mention + text + MARKER)


def lines_of(body):
    return (body or "").replace("\r\n", "\n").split("\n")


def normalize(body):
    """Ignore checkbox and commit suffix edits when deciding whether to rerun an issue."""
    # Line endings kept: a body without ticks hashes as it always did.
    out = []
    for line in (body or "").split("\n"):
        cr = "\r" if line.endswith("\r") else ""
        m = CHECK.match(line.removesuffix("\r"))
        out.append(f"{m[1]} {m[3]}{m[4]}{cr}" if m else line)
    return "\n".join(out)


def checklist(body):
    """The body's checklist items, in order, with the `##` section each is in."""
    items, section = [], ""
    for line in lines_of(body):
        if line.startswith("## "):
            section = line[3:].strip()
        elif m := CHECK.match(line):
            items.append({"section": section, "done": m[2] != " ", "text": m[4]})
    return items


def sentence(text):
    return text.strip().rstrip(".") + "."


def edit_checklist(body, items, done, decisions, replaced):
    """`body` with the `done` items (indices into `items`) ticked, the
    `replaced` decisions struck through and the new `decisions` added at the
    end of `## Decisions`. Items are found by their text: the body may have
    been edited since `items` was read from it."""
    lines = lines_of(body)

    def find(i):
        for n, line in enumerate(lines):
            m = CHECK.match(line)
            if m and m[4] == items[i]["text"]:
                return n, m
        return None, None

    for i in done:
        n, m = find(i)
        if m and m[2] == " ":
            lines[n] = f"{m[1]}x{m[3]}{m[4]}"
    for r in replaced:
        n, m = find(r["item"])
        if m and not m[4].startswith("~~"):
            lines[n] = f"{m[1]} {m[3]}~~{m[4]}~~ Replaced by {r['by'].strip()}: {sentence(r['why'])}"
    new = [f"- [x] {d['decision'].strip().rstrip('.:')}: {sentence(d['why'])}" for d in decisions]
    if new:
        heads = [n for n, line in enumerate(lines) if line.startswith("## ")]
        start = next((n for n in heads if lines[n][3:].strip() == "Decisions"), None)
        if start is not None:
            end = next((n for n in heads if n > start), len(lines))
            while end > start + 1 and not lines[end - 1].strip():
                end -= 1
            lines[end:end] = new
        else:
            # Before the work, or else at the end, ahead of any trailing
            # HTML comments (a plan script's marker).
            at = next((n for n in heads if lines[n][3:].strip() == "Work"), None)
            if at is None:
                at = len(lines)
                while at and (not lines[at - 1].strip() or lines[at - 1].startswith("<!--")):
                    at -= 1
                lines[at:at] = ["", "## Decisions", *new]
            else:
                lines[at:at] = ["## Decisions", *new, ""]
    return "\n".join(lines)


def set_needs_info(repo, number, token, on):
    if on:
        api("POST", f"/repos/{repo}/issues/{number}/labels", token, {"labels": [NEEDS_INFO]})
        return
    try:
        api("DELETE", f"/repos/{repo}/issues/{number}/labels/{urllib.parse.quote(NEEDS_INFO)}", token)
    except RuntimeError:
        pass  # wasn't there


def publish(repo, path, installation, issue, is_pr, branch, base, start, remote, feedback_on, result, thread, items):
    """Push, open or update the PR, and keep the issue's checklist. Returns
    the updated issue body (if any) and whether the agent needs feedback."""
    repo_full, number = repo.full, issue["number"]
    # A fresh token: the agents may have run for most of the last one's hour.
    token = TOKENS.get(installation)
    # Use the bare clone because the agent can redirect its worktree's .git file.
    head = rev(f"refs/heads/{branch}", repo.bare)
    # The agent's own commits: past what it started from, even once a
    # rebase onto `base` has rewritten the start branch's commits.
    ahead = int(git("rev-list", "--count", "--cherry-pick", "--right-only", f"origin/{start}...refs/heads/{branch}", cwd=repo.bare).stdout.strip())
    replies = result.get("replies")
    if result["status"] != "done" or ahead == 0:
        feedback(repo_full, feedback_on, token, result["summary"] or "I'm blocked; see the replies.", replies, thread)
        set_needs_info(repo_full, number, token, True)
        return None, True
    if head != remote:
        git("push", "--quiet", f"--force-with-lease=refs/heads/{branch}:{remote or ''}", "origin", f"refs/heads/{branch}:refs/heads/{branch}", cwd=repo.bare, token=token)
    if is_pr:
        feedback(repo_full, number, token, "", replies, thread)
        review(repo_full, number, token, thread)
        return None, False
    body = keep_checklist(repo, issue, start, branch, result, items, token)
    title = result.get("title") or issue["title"]
    pr_body = f"{result.get('body') or result['summary']}\n\nCloses #{number}"
    if feedback_on != number:
        if result.get("title") or result.get("body"):
            api("PATCH", f"/repos/{repo_full}/pulls/{feedback_on}", token, {"title": title, "body": pr_body})
        feedback(repo_full, feedback_on, token, "", replies, thread)
        review(repo_full, feedback_on, token, thread)
        return body, False
    pr, _ = api("POST", f"/repos/{repo_full}/pulls", token, {"title": title, "head": branch, "base": base, "body": pr_body})
    api("POST", f"/repos/{repo_full}/issues/{pr['number']}/labels", token, {"labels": [LABEL]})
    review(repo_full, pr["number"], token, thread)
    return body, False


def keep_checklist(repo, issue, base, branch, result, items, token):
    """Record only pushed work. Return the updated body if the original issue was unchanged."""
    if not items:
        return None
    done = set()
    for s in result.get("steps") or []:
        sha = rev(s["commit"], repo.bare)
        pushed = sha and not git("merge-base", "--is-ancestor", sha, f"refs/heads/{branch}", cwd=repo.bare, check=False).returncode
        new = pushed and git("merge-base", "--is-ancestor", sha, f"origin/{base}", cwd=repo.bare, check=False).returncode
        if new:
            done |= {i - 1 for i in s["items"] if 0 < i <= len(items) and items[i - 1]["section"] == "Work"}
    replaced = [r | {"item": r["item"] - 1} for r in result.get("replaced") or [] if 0 < r["item"] <= len(items) and items[r["item"] - 1]["section"] == "Decisions"]
    decisions = result.get("decisions") or []
    if not (done or replaced or decisions):
        return None
    number = issue["number"]
    current = get(f"/repos/{repo.full}/issues/{number}", token)
    body = edit_checklist(current.get("body") or "", items, done, decisions, replaced)
    if body != "\n".join(lines_of(current.get("body"))):
        api("PATCH", f"/repos/{repo.full}/issues/{number}", token, {"body": body})
    same = (current["title"], normalize(current.get("body"))) == (issue["title"], normalize(issue.get("body")))
    return body if same else None


def checklist_text(items):
    if not items:
        return ""
    rows = "\n".join(f"{n}. [{i['section'] or 'no section'}] [{'x' if i['done'] else ' '}] {i['text']}" for n, i in enumerate(items, 1))
    return f"\n## The issue's checklist\n\nRefer to items by these numbers.\n\n{rows}\n"


def review(repo_full, number, token, thread):
    """(Re-)request a review: GitHub's own way to say a PR is ready for you."""
    if not thread.person:
        return
    try:
        # GitHub refuses a review request to the PR's own author.
        if get(f"/repos/{repo_full}/pulls/{number}", token)["user"]["login"] == thread.person:
            return
        api("POST", f"/repos/{repo_full}/pulls/{number}/requested_reviewers", token, {"reviewers": [thread.person]})
    except RuntimeError as e:
        log(f"{repo_full}#{number}: review request: {e}")
