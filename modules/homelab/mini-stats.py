"""Serve the four Glances v4 endpoints Homepage reads from one Prometheus snapshot."""

import json
import sys
import time
from http.server import BaseHTTPRequestHandler, HTTPServer
from urllib.parse import urlencode
import urllib.request


def snapshot(url, instance):
    node = f'job="node",instance="{instance}"'
    query = f'''
        100 * (1 - avg(rate(node_cpu_seconds_total{{{node},mode="idle"}}[1m])))
        or {{ {node},__name__=~"node_load15|node_memory_Mem(Available|Total)_bytes" }}
        or {{ {node},__name__=~"node_filesystem_(avail|size)_bytes",mountpoint=~"/|/mnt/hdd" }}
    '''
    with urllib.request.urlopen(url + "/api/v1/query?" + urlencode({"query": query}), timeout=3) as response:
        rows = json.load(response)["data"]["result"]
    values = {}
    for row in rows:
        metric = row["metric"]
        # The aggregated CPU expression has no metric name.
        key = metric.get("__name__", "cpu"), metric.get("mountpoint")
        values[key] = float(row["value"][1])

    available = values["node_memory_MemAvailable_bytes", None]
    total = values["node_memory_MemTotal_bytes", None]
    disks = []
    for path in ("/", "/mnt/hdd"):
        free = values.get(("node_filesystem_avail_bytes", path))
        size = values.get(("node_filesystem_size_bytes", path))
        # Homepage labels disks by position. Never show the HDD in the root slot.
        if free is None or not size:
            break
        disks.append(dict(mnt_point=path, free=free, size=size, percent=100 * (1 - free / size)))
    return {
        "/api/4/cpu": {"total": values["cpu", None]},
        "/api/4/load": {"min15": values["node_load15", None]},
        "/api/4/mem": dict(available=available, total=total, percent=100 * (1 - available / total)),
        "/api/4/fs": disks,
    }


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        if time.monotonic() >= self.server.expires:
            try:
                self.server.stats = snapshot(*sys.argv[2:])
            except (OSError, ValueError, KeyError, ZeroDivisionError):
                self.server.stats = None
            self.server.expires = time.monotonic() + 15
        if self.server.stats is None:
            self.send_error(503)
        elif self.path not in self.server.stats:
            self.send_error(404)
        else:
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.end_headers()
            self.wfile.write(json.dumps(self.server.stats[self.path]).encode())

    def log_request(self, *args):
        pass


if __name__ == "__main__":
    with HTTPServer(("127.0.0.1", int(sys.argv[1])), Handler) as server:
        server.expires = 0
        server.serve_forever()
