"""Remux the authenticated primary stream to the internal go2rtc publisher."""

import http.client
import subprocess
import sys
from urllib.parse import urlsplit

from settings import credentials

target = sys.argv[1]
url = urlsplit(target)
if (
    url.scheme != "rtsp"
    or url.hostname not in ("localhost", "127.0.0.1", "::1")
    or url.port != 8554
):
    sys.exit(1)
token = credentials()["token"]
conn = http.client.HTTPConnection("127.0.0.1", 8791, timeout=30)
conn.request("GET", "/api/stream", headers={"Authorization": "Bearer " + token})
res = conn.getresponse()
if res.status != 200:
    sys.exit(1)
args = [
    "ffmpeg",
    "-nostdin",
    "-loglevel",
    "quiet",
    "-fflags",
    "nobuffer",
    "-probesize",
    "500000",
    "-analyzeduration",
    "1000000",
    "-f",
    "h264",
    "-i",
    "pipe:0",
    "-an",
    "-c:v",
    "copy",
    "-rtsp_transport",
    "tcp",
    "-f",
    "rtsp",
    target,
]
with subprocess.Popen(args, stdin=subprocess.PIPE) as ff:
    while data := res.read1(65536):
        ff.stdin.write(data)
        ff.stdin.flush()
