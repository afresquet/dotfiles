import asyncio
import io
import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import AsyncMock, Mock, patch

import route
import settings

with patch.dict(sys.modules, furbo_p2p=Mock(), furbo_bridge=Mock()):
    import pair
    import server


class Furbo(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.secret = self.root / "private"
        self.value = dict(email="test@example.org", password="private-pass", token="A" * 40)
        self.secret.write_text(json.dumps(self.value))
        self.enterContext(patch.object(settings, "SECRET", self.secret))

    def test_route(self):
        for mode in ["LAN", "P2P", "relay", "unexpected"]:
            with patch.object(route.http.client, "HTTPConnection") as http:
                response = io.BytesIO(
                    json.dumps(dict(connected=True, streaming=True, session_mode=mode)).encode()
                )
                response.status = 200
                http.return_value.getresponse.return_value = response
                self.assertEqual(
                    route.route(),
                    "No confirmed route" if mode == "unexpected" else mode + " (streaming)",
                )
                self.assertEqual(http.return_value.request.call_args.args, ("GET", "/api/status"))

    def test_serve_without_ha(self):
        self.assertEqual(settings.credentials(), self.value)
        self.secret.write_text(json.dumps(dict(self.value, ha="old")))
        self.assertEqual(settings.credentials()["token"], self.value["token"])
        with (
            patch.object(server, "configure"),
            patch.object(server.bridge, "PAN_NEEDS_STOP", frozenset({"MC0030"})),
            patch.object(server.bridge, "PAN_MAX_HOLD", 3.0),
            patch.object(
                server.fp,
                "_load_session",
                return_value=dict(devices=[dict(Id="42", ProductId="FB0030")]),
            ),
            patch.object(server.Path, "write_text"),
            patch.object(server.asyncio, "create_subprocess_exec", return_value=AsyncMock()),
            patch.object(server.bridge, "serve", new_callable=AsyncMock) as serve,
            patch.object(server.os, "_exit"),
        ):
            asyncio.run(server.run())
            self.assertEqual(server.bridge.PAN_NEEDS_STOP, {"FB0030", "MC0030"})
            self.assertEqual(server.bridge.PAN_MAX_HOLD, 0.6)
        serve.assert_awaited_once()
        self.assertEqual(serve.await_args.args[0].device, "42")
        cfg = server.config("42", self.value["token"])
        self.assertNotIn(self.value["token"], str(cfg))
        self.assertFalse(cfg["api"]["listen"] or cfg["webrtc"]["listen"])
        self.assertIn("furbo_42", cfg["streams"])

    def test_pair(self):
        session = self.root / "session"
        camera = dict(Id="42", ProductId="FB0030")
        for devices in [[], [camera, camera], [dict(camera, Id="../bad")], [camera]]:
            session.write_text("original")

            async def login():
                pair.fp.SESSION_FILE.write_text("candidate")
                return dict(devices=devices)

            with (
                patch.object(pair, "fp", Mock(SESSION_FILE=session, cloud_login=login)),
                patch.object(pair, "configure"),
                patch.object(pair.sys.stdin, "isatty", return_value=True),
                patch("builtins.input"),
            ):
                if devices == [camera]:
                    pair.pair()
                    self.assertEqual(session.read_text(), "candidate")
                else:
                    with self.assertRaises(ValueError):
                        pair.pair()
                    self.assertEqual(session.read_text(), "original")
                self.assertFalse((self.root / "pairing.json").exists())

    def test_credentials(self):
        for field in self.value:
            self.secret.write_text(json.dumps({**self.value, field: ""}))
            with self.assertRaises(ValueError):
                settings.credentials()

    def test_launcher(self):
        for name, script in [
            ("podman", 'echo "$@" >> "$HOME/args"\n[[ $1 != image ]]'),
            ("systemctl", '[[ -f "$HOME/old" ]]'),
        ]:
            path = self.root / name
            path.write_text("#!" + shutil.which("bash") + "\n" + script + "\n")
            path.chmod(0o700)
        env = dict(
            os.environ,
            HOME=str(self.root),
            PATH=str(self.root) + ":" + os.environ["PATH"],
            FURBO_IMAGE="test-image",
            FURBO_CONTEXT="context",
            FURBO_CODE="code",
            FURBO_CREDENTIALS=str(self.secret),
        )

        def launch(mode):
            return subprocess.run(
                ["bash", "launch.sh", mode], env=env, stdin=subprocess.DEVNULL
            ).returncode

        self.assertEqual(launch("build"), 0)
        self.assertNotEqual(launch("pair"), 0)
        self.assertNotEqual(launch("serve"), 0)
        (self.root / ".local/share/ha-furbo/data/furbo_session.json").write_text("{}")
        (self.root / "old").touch()
        self.assertNotEqual(launch("serve"), 0)
        (self.root / "old").unlink()
        self.assertEqual(launch("serve"), 0)
        self.secret.unlink()
        self.assertNotEqual(launch("serve"), 0)
        args = (self.root / "args").read_text()
        self.assertIn("python -B /local/server.py", args)
        self.assertIn("build --http-proxy=false", args)
        self.assertEqual(args.count("run --rm"), 1)
        self.assertEqual(args.count("-p "), 2)
        for port in ("8791", "8554"):
            self.assertIn(f"-p 127.0.0.1:{port}:{port}/tcp", args)
        for flag in ("--cap-drop=all", "--log-driver=none", "--read-only", ":/run/furbo.json:ro"):
            self.assertIn(flag, args)
        for secret in self.value.values():
            self.assertNotIn(secret, args)


unittest.main()
