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
        with patch.object(bot, "TURN", return_value=("a" * 4001, "new")) as turn, patch.object(bot, "telegram") as send:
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
        with patch.object(bot, "TURN", side_effect=KeyboardInterrupt) as turn, patch.object(bot, "telegram") as send:
            with self.assertRaises(KeyboardInterrupt):
                bot.deliver(db)
            db.close()
            db = bot.inbox()
            self.assertTrue(bot.deliver(db))
            self.assertIn("interrupted", send.call_args.kwargs["text"])
            turn.assert_called_once()
        db.close()

    def test_timeout(self):
        with patch.object(subprocess, "run", side_effect=subprocess.TimeoutExpired("exe", 1)):
            for run in (bot.codex, bot.antigravity):
                reply, conversation = run("hello", "old")
                self.assertIn("timed out", reply)
                self.assertEqual(conversation, "old")


unittest.main()
