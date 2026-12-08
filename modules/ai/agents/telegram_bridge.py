"""Telegram for a coding agent without a channel of its own (Codex,
Antigravity): polls the bot for the one allowed chat's messages, runs each as
the next turn of one ongoing conversation, and sends the answer back.

Run from the session's directory as `telegram-bridge <agent> <its exe>`, with
TELEGRAM_BOT_TOKEN and TELEGRAM_CHAT_ID in the environment. `/new` starts a
fresh conversation.
"""

import json
import os
import subprocess
import sys
import time
import urllib.request
from pathlib import Path

AGENT, EXE = sys.argv[1:3]
TOKEN = os.environ["TELEGRAM_BOT_TOKEN"]
CHAT = os.environ["TELEGRAM_CHAT_ID"]
# The conversation every message continues. One per agent: the directory is
# shared, and one agent's ID means nothing to another.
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


def send(text):
    # Telegram's limit is 4096 characters a message.
    for i in range(0, len(text), 4000):
        telegram("sendMessage", chat_id=CHAT, text=text[i:i + 4000])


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


def handle(text):
    if text.strip() == "/new":
        CONVERSATION.unlink(missing_ok=True)
        send("Started a new conversation.")
        return
    telegram("sendChatAction", chat_id=CHAT, action="typing")
    conversation = CONVERSATION.read_text().strip() if CONVERSATION.exists() else ""
    reply, conversation = TURN(text, conversation)
    if conversation:
        CONVERSATION.write_text(conversation)
    send(reply.strip() or "(no answer)")


def main():
    offset = int(OFFSET.read_text().strip()) if OFFSET.exists() else 0
    while True:
        try:
            # A long poll: Telegram holds the request until a message comes.
            updates = telegram("getUpdates", patience=70, offset=offset, timeout=50, allowed_updates=["message"])
        except Exception as e:
            print(f"getUpdates: {redact(e)}", flush=True)
            time.sleep(5)
            continue
        for update in updates:
            offset = update["update_id"] + 1
            OFFSET.write_text(str(offset))
            message = update.get("message") or {}
            # Only the owner's chat; anyone else's messages are dropped.
            if str(message.get("chat", {}).get("id")) != CHAT or not message.get("text"):
                continue
            print(f"> {message['text']}", flush=True)
            try:
                handle(message["text"])
            except Exception as e:
                err = redact(e)
                print(f"failed: {err}", flush=True)
                try:
                    send(f"I failed: {err}")
                except Exception:
                    pass


main()
