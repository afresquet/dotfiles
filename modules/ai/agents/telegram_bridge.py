"""Run one persistent conversation for the configured Telegram chat. Send /new to reset it."""

import json
import os
import sqlite3
import subprocess
import sys
import time
import urllib.request
from pathlib import Path

AGENT, EXE = sys.argv[1:3]
TOKEN = os.environ["TELEGRAM_BOT_TOKEN"]
CHAT = os.environ["TELEGRAM_CHAT_ID"]
# Agents share a directory but use incompatible conversation IDs.
CONVERSATION = Path(f"conversation-{AGENT}")
OFFSET = Path(f"offset-{AGENT}")
TURN_TIMEOUT = 1800


def redact(err):
    return str(err).replace(TOKEN, "<redacted>")


def telegram(method, patience=30, **params):
    req = urllib.request.Request(
        f"https://api.telegram.org/bot{TOKEN}/{method}",
        data=json.dumps(params).encode(),
        headers={"Content-Type": "application/json"},
    )
    with urllib.request.urlopen(req, timeout=patience) as r:
        return json.load(r)["result"]


def failure(run):
    return (run.stderr.strip() or f"{AGENT} exited {run.returncode} without an answer")[-3000:]


def codex(text, conversation):
    last = Path("last-message")
    last.unlink(missing_ok=True)
    try:
        run = subprocess.run(
            [
                # What leaves the workspace sandbox goes to automatic review, as
                # nobody is there to approve it.
                EXE, "exec", "--approve-for-me",
                *(["resume", conversation] if conversation else []),
                "--skip-git-repo-check", "--json", "--output-last-message", str(last), "-",
            ],
            input=text, capture_output=True, text=True, timeout=TURN_TIMEOUT,
        )
    except subprocess.TimeoutExpired:
        return f"{AGENT} timed out after {TURN_TIMEOUT}s", conversation
    for line in run.stdout.splitlines():
        try:
            event = json.loads(line)
        except ValueError:
            continue
        if event.get("type") == "thread.started":
            conversation = event["thread_id"]
    return (last.read_text() if last.exists() else failure(run)), conversation


def antigravity(text, conversation):
    try:
        run = subprocess.run(
            [
                EXE, "--output-format", "json", "--sandbox", "--mode", "auto",
                *(["--conversation", conversation] if conversation else []),
                f"--print={text}",
            ],
            stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=TURN_TIMEOUT,
        )
    except subprocess.TimeoutExpired:
        return f"{AGENT} timed out after {TURN_TIMEOUT}s", conversation
    try:
        out = json.loads(run.stdout)
    except ValueError:
        return failure(run), conversation
    return out.get("response") or out.get("error") or failure(run), out.get("conversation_id") or conversation


TURN = {"codex": codex, "antigravity": antigravity}[AGENT]


def inbox():
    # Keep offsets and messages in one transaction. Import the old files once.
    db = sqlite3.connect(f"inbox-{AGENT}.sqlite")
    db.execute("PRAGMA secure_delete = ON")
    db.execute("CREATE TABLE IF NOT EXISTS cursor (id INTEGER PRIMARY KEY, offset INTEGER, conversation TEXT)")
    db.execute("CREATE TABLE IF NOT EXISTS messages (id INTEGER PRIMARY KEY, body TEXT, reply TEXT)")
    with db:
        if not db.execute("SELECT 1 FROM cursor").fetchone():
            offset = int(OFFSET.read_text().strip()) if OFFSET.exists() else 0
            conversation = CONVERSATION.read_text().strip() if CONVERSATION.exists() else ""
            db.execute("INSERT INTO cursor VALUES (1, ?, ?)", (offset, conversation))
    return db


def enqueue(db, updates):
    with db:
        for update in updates:
            uid = update["update_id"]
            message = update.get("message") or {}
            if str(message.get("chat", {}).get("id")) == CHAT and message.get("text"):
                db.execute("INSERT OR IGNORE INTO messages(id, body) VALUES (?, ?)", (uid, message["text"]))
            db.execute("UPDATE cursor SET offset = ?", (uid + 1,))


def deliver(db):
    row = db.execute("SELECT id, body, reply FROM messages ORDER BY id LIMIT 1").fetchone()
    if not row:
        return False
    uid, text, reply = row
    if reply is None:
        conversation, = db.execute("SELECT conversation FROM cursor").fetchone()
        if text.strip() == "/new":
            reply, conversation = "Started a new conversation.", ""
        else:
            try:
                telegram("sendChatAction", chat_id=CHAT, action="typing")
            except Exception:
                pass  # The typing indicator is optional.
            # A crash inside a turn leaves its external effects unknown. Tell
            # the owner instead of silently running the command a second time.
            with db:
                db.execute("UPDATE messages SET reply = ? WHERE id = ?", ("Turn interrupted. Check its effects before resending.", uid))
            try:
                reply, conversation = TURN(text, conversation)
            except Exception as e:
                reply = f"I failed: {redact(e)}"
        reply = redact(reply.strip() or "(no answer)")
        with db:
            db.execute("UPDATE cursor SET conversation = ?", (conversation,))
            db.execute("UPDATE messages SET body = NULL, reply = ? WHERE id = ?", (reply, uid))
    while reply:
        telegram("sendMessage", chat_id=CHAT, text=reply[:4000])
        reply = reply[4000:]
        with db:
            if reply:
                db.execute("UPDATE messages SET reply = ? WHERE id = ?", (reply, uid))
            else:
                db.execute("DELETE FROM messages WHERE id = ?", (uid,))
    return True


def main():
    os.umask(0o077)
    db = inbox()
    while True:
        try:
            if deliver(db):
                continue
            offset, = db.execute("SELECT offset FROM cursor").fetchone()
            updates = telegram("getUpdates", patience=70, offset=offset, timeout=50, allowed_updates=["message"])
            enqueue(db, updates)
        except Exception as e:
            print(f"Telegram: {redact(e)}", flush=True)
            time.sleep(5)


if __name__ == "__main__":
    main()
