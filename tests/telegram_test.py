import os
import sys
import unittest
import subprocess
from unittest.mock import patch

with patch.dict(os.environ, TELEGRAM_BOT_TOKEN="secret", TELEGRAM_CHAT_ID="7"), patch.object(sys, "argv", ["bridge", "codex", "exe"]):
    import telegram_bridge as bot


class Tests(unittest.TestCase):
    def test_restart(self):
        bot.OFFSET.write_text("10")
        bot.CONVERSATION.write_text("old")
        db = bot.inbox()
        bot.enqueue(db, [dict(update_id=i, message=dict(chat=dict(id=i - 4), text="hello")) for i in [10, 11]])
        db.close()
        db = bot.inbox()
        self.assertEqual(db.execute("SELECT offset FROM cursor").fetchone(), (12,))
        with patch.object(bot, "turn", return_value=("a" * 4001, "new")) as turn, patch.object(bot, "telegram") as send:
            send.side_effect = [TimeoutError(), None, TimeoutError()]
            with self.assertRaises(TimeoutError):
                bot.deliver(db)
            db.close()
            db = bot.inbox()
            send.side_effect = None
            self.assertTrue(bot.deliver(db))
            send.assert_called_with("sendMessage", chat_id="7", text="a")
            self.assertFalse(bot.deliver(db))
            turn.assert_called_once_with("hello", "old")
            self.assertEqual(db.execute("SELECT conversation FROM cursor").fetchone(), ("new",))
            bot.enqueue(db, [dict(update_id=12, message=dict(chat=dict(id=7), text="/new"))])
            bot.deliver(db)
            self.assertEqual(db.execute("SELECT conversation FROM cursor").fetchone(), ("",))
        db.close()

    def test_turn_interrupted(self):
        db = bot.inbox()
        bot.enqueue(db, [dict(update_id=13, message=dict(chat=dict(id=7), text="run once"))])
        with patch.object(bot, "turn", side_effect=KeyboardInterrupt) as turn, patch.object(bot, "telegram") as send:
            with self.assertRaises(KeyboardInterrupt):
                bot.deliver(db)
            db.close()
            db = bot.inbox()
            self.assertTrue(bot.deliver(db))
            self.assertIn("interrupted", send.call_args.kwargs["text"])
            turn.assert_called_once()
        db.close()

    def test_login(self):
        with patch.dict(os.environ, HOME=os.getcwd(), TELEGRAM_BOT_TOKEN="secret", TELEGRAM_CHAT_ID="7"), \
                patch.object(subprocess, "run", return_value=subprocess.CompletedProcess([], 1, "", "oauth url")) as run:
            for name in ("antigravity", "codex"):
                with patch.object(bot, "AGENT", name):
                    reply, conversation = bot.turn("hello", "old")
                    self.assertIn("Sign in", reply)
                    self.assertNotIn("oauth", reply)
                    self.assertEqual(conversation, "old")
                    self.assertNotIn("TELEGRAM_BOT_TOKEN", run.call_args.kwargs["env"])
                    self.assertNotIn("TELEGRAM_CHAT_ID", run.call_args.kwargs["env"])
            run.return_value.returncode = 0
            self.assertIn("codex credentials", bot.turn("/status", "old")[0])
            self.assertEqual(run.call_count, 3)

    def test_conversations(self):
        with patch.dict(os.environ, TELEGRAM_BOT_TOKEN="secret"), patch.object(subprocess, "run") as run:
            run.return_value = subprocess.CompletedProcess([], 0, '{"response":"ok","conversation_id":"new"}', "")
            self.assertEqual(bot.antigravity("hello", "old"), ("ok", "new"))
            self.assertIn("old", run.call_args.args[0])
            self.assertNotIn("TELEGRAM_BOT_TOKEN", run.call_args.kwargs["env"])

            def codex(cmd, **kwargs):
                self.assertIn("resume", cmd)
                self.assertNotIn("TELEGRAM_BOT_TOKEN", kwargs["env"])
                bot.Path("last-message").write_text("ok")
                return subprocess.CompletedProcess([], 0, '{"type":"thread.started","thread_id":"new"}', "")

            run.side_effect = codex
            self.assertEqual(bot.codex("hello", "old"), ("ok", "new"))
            run.side_effect = None
            run.return_value = subprocess.CompletedProcess([], 1, '{"error":"oauth","conversation_id":"bad","type":"thread.started","thread_id":"bad"}', "oauth")
            for provider in (bot.codex, bot.antigravity):
                reply, conversation = provider("hello", "old")
                self.assertNotIn("oauth", reply)
                self.assertEqual(conversation, "old")

    def test_timeout(self):
        with patch.object(subprocess, "run", side_effect=subprocess.TimeoutExpired("exe", 1)):
            for run in (bot.codex, bot.antigravity):
                reply, conversation = run("hello", "old")
                self.assertIn("timed out", reply)
                self.assertEqual(conversation, "old")


unittest.main()
