import base64
import datetime
import json
import re
import subprocess
import sys
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path


CFG = json.loads(Path(sys.argv[1]).read_text())
API = "https://api.github.com"
LABEL = CFG["label"]
NEEDS_INFO = CFG["needsInfoLabel"]
PLAN_APPROVED = CFG["planApprovedLabel"]
BRANCH_PREFIX = "agent/issue-"
# Comments from these can steer the agent; anyone else's are never shown to it.
TRUSTED_ASSOCIATIONS = {"OWNER", "MEMBER", "COLLABORATOR"}
# A trusted comment or the issue body can name the branch to start from
# (the dotfiles' failed flake update puts its candidate lock on one).
BASE_MARKER = re.compile(r"<!-- agent-base: ([\w./-]+) -->")
MARKER = "\n\n<!-- github-agent -->"
RUN_LINK = re.compile(r"github\.com/([\w.-]+/[\w.-]+)/actions/runs/(\d+)")
# Older checklists appended commit hashes. Ignore those when comparing items.
CHECK = re.compile(r"^(\s*[-*+] \[)([ xX])(\] )(.*?)(\s+\([0-9a-f]{7,40}(?:, [0-9a-f]{7,40})*(?: on [\w./-]+)?\))?\s*$")


def log(msg):
    print(msg, file=sys.stderr, flush=True)


class NoRedirect(urllib.request.HTTPRedirectHandler):
    # Log downloads redirect to blob storage, which must not get the token.
    def redirect_request(self, *args, **kwargs):
        return None


OPENER = urllib.request.build_opener(NoRedirect)


def api(method, path, token, body=None, raw=False):
    url = path if path.startswith("https://") else API + path
    data = None if body is None else json.dumps(body).encode()
    req = urllib.request.Request(url, data=data, method=method)
    req.add_header("Accept", "application/vnd.github+json")
    req.add_header("X-GitHub-Api-Version", "2022-11-28")
    req.add_header("User-Agent", "github-agent")
    req.add_header("Authorization", f"Bearer {token}")
    if data is not None:
        req.add_header("Content-Type", "application/json")
    try:
        with OPENER.open(req, timeout=60) as r:
            payload = r.read()
            link = r.headers.get("Link", "")
    except urllib.error.HTTPError as e:
        if e.code in (301, 302, 307) and raw:
            with urllib.request.urlopen(e.headers["Location"], timeout=60) as r:
                return r.read().decode("utf-8", "replace"), ""
        detail = e.read().decode("utf-8", "replace")[:500]
        raise RuntimeError(f"{method} {url}: {e.code} {detail}") from None
    if raw:
        return payload.decode("utf-8", "replace"), link
    return (json.loads(payload) if payload else None), link


def get(path, token):
    return api("GET", path, token)[0]


def get_all(path, token, key=None):
    """Every page of a list endpoint (or of `key` in an object endpoint)."""
    sep = "&" if "?" in path else "?"
    url, items = f"{path}{sep}per_page=100", []
    while url:
        page, link = api("GET", url, token)
        items += page[key] if key else page
        nxt = re.search(r'<([^>]+)>;\s*rel="next"', link)
        url = nxt.group(1) if nxt else None
    return items


def b64url(data):
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


def app_jwt():
    """The App authenticates as itself with a JWT signed by its private key."""
    now = int(time.time())
    claims = {"iat": now - 60, "exp": now + 540, "iss": str(CFG["appId"])}
    header = b64url(b'{"alg":"RS256","typ":"JWT"}')
    signing = f"{header}.{b64url(json.dumps(claims).encode())}"
    sig = subprocess.run(
        [CFG["openssl"], "dgst", "-sha256", "-sign", CFG["keyFile"]],
        input=signing.encode(), capture_output=True, check=True,
    ).stdout
    return f"{signing}.{b64url(sig)}"


class Tokens:
    """Reuse installation tokens until ten minutes before expiry."""

    def __init__(self):
        self.lock = threading.Lock()
        self.cache = {}

    def get(self, installation):
        with self.lock:
            token, expires = self.cache.get(installation, (None, 0))
            if expires - time.time() > 600:
                return token
            r, _ = api("POST", f"/app/installations/{installation}/access_tokens", app_jwt())
            expires = datetime.datetime.fromisoformat(r["expires_at"].replace("Z", "+00:00")).timestamp()
            self.cache[installation] = (r["token"], expires)
            return r["token"]


TOKENS = Tokens()
BOT = {}


def bot(token):
    """Cache the App identity for commit attribution and filtering webhook echoes."""
    if not BOT:
        slug = get("/app", app_jwt())["slug"]
        login = f"{slug}[bot]"
        uid = get(f"/users/{urllib.parse.quote(login)}", token)["id"]
        BOT.update(login=login, name=login, email=f"{uid}+{login}@users.noreply.github.com")
    return BOT


def labels_of(obj):
    return {label["name"] for label in obj.get("labels", [])}


def comment(repo, number, token, body):
    api("POST", f"/repos/{repo}/issues/{number}/comments", token, {"body": body})


def trusted(user, association):
    return association in TRUSTED_ASSOCIATIONS or user in CFG["trustedBots"]
