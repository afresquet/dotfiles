"""Serve the paired camera whenever it has power."""

import argparse
import asyncio
import hashlib
import json
import os
from pathlib import Path

import furbo_bridge as bridge
import furbo_p2p as fp
from settings import camera_id, configure, credentials


def config(device, token):
    secret = hashlib.sha256(("furbo-rtsp:" + token).encode()).hexdigest()[:32]
    source = "exec:python -B /local/video.py {output}#killsignal=15#killtimeout=4"
    return {
        "api": {"listen": ""},
        "webrtc": {"listen": ""},
        "log": {"level": "error"},
        "rtsp": {"listen": ":8554", "username": "furbo", "password": secret},
        "streams": {"furbo_" + device: [source], "furbo": [source]},
    }


def arguments(device, token):
    return argparse.Namespace(
        host="0.0.0.0",
        port=8791,
        interval=30,
        token=token,
        device=device,
        lib="/usr/local/lib/libIOTCAPIs_ALL.so",
        region=None,
        tutk_log=None,
        tcp_relay=False,
        timeout=10,
    )


def configure_pan():
    # This FB0030 runs to the end of its travel with 1.3.16's single-packet pan.
    # Use the bridge's timed stop, including its recovery stop on reconnect.
    bridge.PAN_NEEDS_STOP = bridge.PAN_NEEDS_STOP | {"FB0030"}
    bridge.PAN_MAX_HOLD = 0.6


async def run():
    os.umask(0o077)
    value = credentials()
    configure(fp, value)
    device = camera_id(fp._load_session()["devices"])
    configure_pan()
    token = value["token"]
    args = arguments(device, token)
    path = Path("/tmp/rtc.yaml")
    path.write_text(json.dumps(config(device, token)))
    rtc = await asyncio.create_subprocess_exec("go2rtc", "-config", str(path))
    task = asyncio.create_task(bridge.serve(args))
    await asyncio.wait([task, asyncio.create_task(rtc.wait())], return_when=asyncio.FIRST_COMPLETED)
    os._exit(1)


if __name__ == "__main__":
    asyncio.run(run())
