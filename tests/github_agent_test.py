import json
import sys
import unittest
from pathlib import Path
from unittest.mock import patch, Mock

config = dict(label="agent", needsInfoLabel="needs", planApprovedLabel="approved",
              requiredWorkflows={"o/r": ["push:Check", "pull_request:Build"], "o/no-ci": []},
              trustedBots=[], concurrency=0, stateDir="state", reposDir="repos")
Path("cfg.json").write_text(json.dumps(config))
with patch.object(sys, "argv", ["agent", "cfg.json"]):
    import github_agent as agent
    import agent_merge as merge


class Tests(unittest.TestCase):
    def test_runs(self):
        check = dict(workflow_id=1, event="push", name="Check", id=1, status="completed", conclusion="success", html_url="url")
        build = dict(check, workflow_id=2, event="pull_request", name="Build")
        with patch.object(merge.TOKENS, "get"), patch.object(merge, "get_all") as runs, patch.object(merge.time, "sleep"):
            runs.return_value = []
            self.assertTrue(merge.runs_passed("o/r", 1, "abc", -1))
            self.assertTrue(merge.runs_passed("o/other", 1, "abc", -1))
            self.assertIsNone(merge.runs_passed("o/no-ci", 1, "abc", -1))
            runs.return_value = [dict(check, conclusion="skipped")]
            self.assertTrue(merge.runs_passed("o/other", 1, "abc", -1))
            runs.return_value = [check]
            self.assertTrue(merge.runs_passed("o/r", 1, "abc", -1))
            runs.return_value = [check, build, dict(build, id=3, conclusion="failure")]
            self.assertIn("failure", merge.runs_passed("o/r", 1, "abc"))
            runs.side_effect = [[], [], [check], [check, build]]
            self.assertIsNone(merge.runs_passed("o/r", 1, "abc"))

    def test_merge_rechecks_authorization(self):
        pr = dict(head=dict(sha="abc", ref="feature"), base=dict(ref="main"), state="open", labels=[dict(name="agent")])
        vote = dict(id=1, user=dict(login="owner"), state="APPROVED", author_association="OWNER", commit_id="abc")
        for change, reviews, expected in [
            ({}, [vote], True), ({"labels": []}, [vote], False), ({"draft": True}, [vote], False),
            ({"head": dict(sha="def")}, [vote], False), ({}, [dict(vote, state="DISMISSED")], False),
            ({}, [vote, dict(vote, id=2, state="CHANGES_REQUESTED")], False),
        ]:
            with patch.object(merge.TOKENS, "get"), patch.object(merge, "get", side_effect=[pr, pr | change]), \
                    patch.object(merge, "get_all", return_value=reviews), patch.object(merge, "runs_passed", return_value=None), \
                    patch.object(merge, "squash_title", return_value="title"), patch.object(merge, "api") as api:
                merge.merge("o/r", 1, 2, "abc", "owner", 1)
                self.assertEqual(api.called, expected)
                if expected:
                    self.assertEqual(api.call_args.args[3]["sha"], "abc")

    def test_unlabel_cancels_pending_merge(self):
        pending = Mock()
        agent.PENDING_MERGES["o/r", 2] = pending
        with patch.object(agent.QUEUE, "put"):
            agent.route("pull_request", dict(repository=dict(full_name="o/r"), installation=dict(id=1),
                        action="unlabeled", sender=dict(login="owner"), label=dict(name="agent"), pull_request=dict(number=2)))
        pending.set.assert_called_once()
        del agent.PENDING_MERGES["o/r", 2]

    def test_queue(self):
        q = agent.Queue(0, Mock())
        q.put("o/r", 1, 2, force=True)
        q.put("o/r", 1, 2, rebase=True)
        self.assertEqual(q.pending, {("o/r", 2): (1, True, True)})

    def test_retries(self):
        issue = dict(number=4, title="example", state="open", labels=[dict(name="agent")], body="")
        meta = dict(default_branch="main", owner=dict(type="User", login="o"))
        state = Path("state/o/r/4/state.json")
        with patch.object(agent, "get", side_effect=lambda url, token: [] if "pulls?" in url else meta), \
                patch.object(agent, "get_all", return_value=[]), patch.object(agent, "bot", return_value=dict(login="bot")), \
                patch.object(agent, "Repo") as repo, patch.object(agent, "comment"), patch.object(agent.TOKENS, "get"), \
                patch.object(agent.time, "time") as now, patch.object(agent, "log"):
            repo.return_value.sync.side_effect = RuntimeError("unavailable")
            for hour, expected in [(0, 1), (0.5, 1), (1, 2), (2, 2), (3, 3), (7, 4), (24, 4)]:
                now.return_value = hour * 3600
                agent.work("o/r", 1, "token", issue, False)
                self.assertEqual(repo.return_value.sync.call_count, expected)
                self.assertEqual(json.loads(state.read_text())["status"], "failed")


unittest.main()
