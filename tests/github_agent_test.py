import json
import os
import pwd
import shutil
import signal
import socket
import subprocess
import agent_sessions
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch, Mock

config = dict(agent=dict(name="antigravity"), label="agent", needsInfoLabel="needs", planApprovedLabel="approved",
              requiredWorkflows={"o/r": ["push:Check", "pull_request:Build"], "o/no-ci": []},
              trustedBots=[], concurrency=0, stateDir="state", reposDir="repos")
Path("cfg.json").write_text(json.dumps(config))
with patch.object(sys, "argv", ["agent", "cfg.json"]):
    import agent_execution as execution
    import github_agent as agent
    import agent_merge as merge


class Tests(unittest.TestCase):
    def test_coordinator_build_handoff(self):
        prompt = Path(agent.__file__).with_name("coordinator.md").read_text()
        prompt = " ".join(prompt.split())
        self.assertIn("Do not run Nix", prompt)
        self.assertIn("reproduction, choose `implement`", prompt)

    def test_registry(self):
        registry = json.loads(Path(os.environ["AGENT_REGISTRY"]).read_text())
        self.assertEqual(set(registry["github"]), set(agent_sessions.PROVIDERS))
        self.assertEqual(registry["telegram"], {"claude": True, "codex": False, "antigravity": False})

    def test_credentials(self):
        secret = Path("credential")
        secret.write_text(" wrapped\n token ")
        cfg = dict(credentialFile=str(secret), stateDir="codex")
        env = dict(HOME=os.getcwd())
        self.assertEqual(agent_sessions.authenticate("claude", "exe", env, cfg)["CLAUDE_CODE_OAUTH_TOKEN"], "wrappedtoken")
        secret.write_text("invalid")
        with self.assertRaises(agent.AuthError):
            agent_sessions.authenticate("codex", "exe", env, cfg)
        auth = Path("codex/auth.json")
        self.assertFalse(auth.exists())
        secret.write_text('{"seed": true}')
        with patch.object(subprocess, "run", return_value=Mock(returncode=0)) as run:
            self.assertEqual(agent_sessions.authenticate("codex", "exe", env, cfg)["CODEX_HOME"], "codex")
            self.assertEqual(auth.stat().st_mode & 0o777, 0o600)
            auth.write_text('{"refreshed": true}')
            agent_sessions.authenticate("codex", "exe", env, cfg)
            self.assertEqual(json.loads(auth.read_text()), {"refreshed": True})
            self.assertEqual(run.call_args.args[0], ["exe", "login", "status"])
            agent_sessions.authenticate("antigravity", "agy", env, {}, login=True)
            self.assertEqual(run.call_args_list[-2].args[0], ["agy", "login", "--no-browser"])
            self.assertEqual(run.call_args.args[0], ["agy", "login", "--status"])
            for call in run.call_args_list[-2:]:
                self.assertEqual(call.kwargs["env"]["AGY_CLI_FORCE_FILE_TOKEN_STORAGE"], "true")
            run.return_value.returncode = 1
            with self.assertRaises(agent.AuthError):
                agent_sessions.authenticate("antigravity", "agy", env, {})

    def test_structured_sessions(self):
        out = Path.cwd()
        settings = out / "settings.json"
        settings.write_text("{}")
        transcript = out / "result.jsonl"
        for name, spec in [("claude", ["--settings", str(settings)]), ("codex", {"filesystem": {}})]:
            provider = dict(name=name, exe=name, model="override", phases=dict(coordinator=spec))
            cmd, _, prompt, read = agent_sessions.session(provider, "coordinator", "hello", out, out,
                                                         execution.COORDINATOR_SCHEMA, [], ["/protected"])
            self.assertEqual(prompt, "hello")
            self.assertEqual(cmd[cmd.index("--model") + 1], "override")
            expected = {"decision": "skip", "comment": "ok"}
            if name == "claude":
                actual = json.loads(Path(cmd[cmd.index("--settings") + 1]).read_text())
                self.assertIn("/protected", actual["sandbox"]["filesystem"]["denyWrite"])
                transcript.write_text("[]\n" + json.dumps(dict(type="result", structured_output=expected)))
            else:
                self.assertIn('"/protected" = "read"', " ".join(cmd))
                Path(cmd[cmd.index("--output-last-message") + 1]).write_text(json.dumps(dict(expected, replies=None)))
            self.assertEqual(read(transcript), expected)

    def test_antigravity_socket_policy(self):
        sandbox = dict(filesystem=dict(allowWrite=[], denyWrite=[]), network=dict(allowAllUnixSockets=True))
        writer = dict(sandbox=sandbox, write=True, socketGuard="/guard", unixSockets=["/daemon", "/cache"])
        provider = dict(name="antigravity", model=None, exe="agy", sandboxExe="srt", sandboxTmp="tmp",
                        phases=dict(coordinator=dict(sandbox=sandbox, write=False), implementer=writer))

        def launch(phase):
            cmd, *_ = agent_sessions.session(provider, phase, "test", ".", Path.cwd(), {}, [], [])
            enabled = json.loads(Path(cmd[2]).read_text())["network"]["allowAllUnixSockets"]
            return enabled, cmd[4:cmd.index("agy")]

        self.assertEqual(launch("implementer"), (True, ["/guard", "/daemon", "/cache"]))
        self.assertEqual(launch("coordinator"), (False, []))
        for field in ("socketGuard", "unixSockets"):
            with patch.dict(writer):
                del writer[field]
                with self.assertRaises(ValueError):
                    launch("implementer")

    if sys.platform == "linux":
        def test_socket_guard(self):
            with tempfile.TemporaryDirectory() as tmp:
                root = Path(tmp)
                for name in ("daemon", "cache", "unrelated"):
                    listener = socket.socket(socket.AF_UNIX)
                    self.addCleanup(listener.close)
                    listener.bind(str(root / name))
                    listener.listen(4)

                def run(cache, script=""):
                    return subprocess.run([os.environ["SOCKET_GUARD"], root / "daemon", root / cache,
                                           sys.executable, "-c", script], cwd=tmp, capture_output=True)

                probe = run("cache", """
import errno, socket
for name in ("daemon", "cache", "unrelated"):
    with socket.socket(socket.AF_UNIX) as client:
        try:
            client.connect(name)
        except OSError as exc:
            assert name == "unrelated" and exc.errno in (errno.EACCES, errno.EPERM)
        else:
            assert name != "unrelated"
""")
                if b"requires Landlock ABI" in probe.stderr:
                    self.assertNotEqual(probe.returncode, 0)
                    return
                self.assertEqual(probe.returncode, 0, probe.stderr)
                self.assertEqual(run("missing").returncode, 0)
                (root / "link").symlink_to("unrelated")
                self.assertNotEqual(run("link").returncode, 0)
                (root / "plain").touch()
                self.assertNotEqual(run("plain").returncode, 0)
                (root / "hardlink").hardlink_to(root / "unrelated")
                self.assertNotEqual(run("hardlink").returncode, 0)
                (root / "daemon").unlink()
                self.assertNotEqual(run("cache").returncode, 0)

    def test_sandbox_check(self):
        sandbox = dict(filesystem=dict(allowWrite=[], denyWrite=[], denyRead=["/run/agenix"]))
        provider = dict(name="antigravity", model=None, exe="agy", sandboxExe="srt", sandboxTmp="tmp",
                        phases=dict(coordinator=dict(sandbox=sandbox, write=False)))
        cfg = dict(user=pwd.getpwuid(os.getuid()).pw_name, home=os.getcwd(), agent=provider, path=os.environ["PATH"],
                   shell="bash", git=shutil.which("git"), caFile="ca", timeoutMinutes=1)
        real_run = subprocess.run

        def run(cmd, **kwargs):
            if cmd[0] == cfg["git"]:
                self.assertEqual(kwargs["timeout"], 10)
                return real_run(cmd, **kwargs)
            self.assertEqual(kwargs["env"]["AGY_CLI_FORCE_FILE_TOKEN_STORAGE"], "true")
            if cmd[0] == "agy":
                self.assertEqual(cmd, ["agy", "login", "--status"])
            else:
                self.assertEqual(kwargs["env"]["XDG_CACHE_HOME"], "tmp")
                self.assertEqual(cmd[:2], ["srt", "-s"])
                self.assertEqual(cmd[3:5], ["--", "agy"])
                fs = json.loads(Path(cmd[2]).read_text())["filesystem"]
                self.assertEqual(fs["denyRead"], ["/run/agenix"])
                self.assertEqual(fs["allowWrite"], [])
                self.assertTrue(any(p.endswith("/.bare/hooks") for p in fs["denyWrite"]))
                kwargs["stdout"].write('{"event":"result","result":{"structured_output":{"ok":true}}}\n')
            return Mock(returncode=0)

        with patch.dict(agent.CFG, cfg), patch.object(subprocess, "run", side_effect=run), patch("os.umask"):
            with patch.object(execution, "probe", side_effect=lambda cmd, data, **kw: run(cmd, **kw).returncode), patch("builtins.print") as progress:
                execution.auth_command(["check"])
                for index, stage in enumerate(["Git", "credentials", "sandbox", "model"]):
                    call = progress.call_args_list[index]
                    self.assertIn(stage, call.args[0])
                    self.assertTrue(call.kwargs["flush"])

            def fail(cmd, data, **kwargs):
                kwargs["stderr"].write("secret: permission denied")
                return 1

            with patch.object(execution, "probe", side_effect=fail), self.assertRaises(SystemExit) as failure:
                execution.auth_command(["check"])
            self.assertIn("permissions", str(failure.exception))
            self.assertNotIn("secret", str(failure.exception))

            def timeout(cmd, data, **kwargs):
                kwargs["stdout"].write('{"error":"private x509: unknown authority"}')
                kwargs["stdout"].flush()
                raise subprocess.TimeoutExpired(cmd, 90)

            with patch.object(execution, "probe", side_effect=timeout), self.assertRaises(SystemExit) as failure:
                execution.auth_command(["check"])
            self.assertIn("90s (TLS", str(failure.exception))
            self.assertNotIn("private", str(failure.exception))

            with patch.object(execution, "git", side_effect=subprocess.TimeoutExpired("private", 10)):
                with self.assertRaisesRegex(SystemExit, "^Git init timed out after 10s$"):
                    execution.auth_command(["check"])

    def test_probe_cleanup(self):
        for error in (subprocess.TimeoutExpired("private", 90), KeyboardInterrupt()):
            with patch.object(subprocess, "Popen") as launch, patch("os.killpg") as kill:
                child = launch.return_value.__enter__.return_value
                child.communicate.side_effect = error
                with self.assertRaises(type(error)):
                    execution.probe(["srt"], "")
                self.assertTrue(launch.call_args.kwargs["start_new_session"])
                child.communicate.assert_called_once_with("", timeout=90)
                kill.assert_called_once_with(child.pid, signal.SIGKILL)
                launch.return_value.__exit__.assert_called_once()

    def test_job_timeout(self):
        session = (["mock"], {}, "", lambda path: {"ok": True})
        with patch.dict(agent.CFG, timeoutMinutes=37), patch.object(execution, "environment", return_value={}), \
                patch.object(execution, "git"), patch.object(agent_sessions, "session", return_value=session), \
                patch.object(subprocess, "run", return_value=Mock(returncode=0)) as run:
            execution.run_agent("coordinator", "", Path.cwd(), Path.cwd(), {})
            self.assertEqual(run.call_args.kwargs["timeout"], 37 * 60)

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
                self.assertIn("`github-agent-watch 'o/r#4'`", agent.comment.call_args.args[3])
            with patch.dict(agent.CFG["agent"], name="codex"):
                repo.return_value.sync.side_effect = agent.AuthError("signed out")
                with patch.object(agent, "comment") as comment:
                    for _ in range(5):
                        agent.work("o/r", 1, "token", issue, False)
                        self.assertEqual(json.loads(state.read_text())["status"], "auth")
                    comment.assert_called_once()
                self.assertEqual(repo.return_value.sync.call_count, 9)


unittest.main()
