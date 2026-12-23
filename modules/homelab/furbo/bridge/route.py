"""Report only the current SDK transport without initiating a camera connection."""

import http.client
import json

from settings import credentials


def route():
    conn = http.client.HTTPConnection("127.0.0.1", 8791, timeout=3)
    try:
        conn.request(
            "GET", "/api/status", headers={"Authorization": "Bearer " + credentials()["token"]}
        )
        response = conn.getresponse()
        if response.status == 503:
            return "Standby"
        if response.status == 200:
            status = json.load(response)
            mode = status.get("session_mode")
            if status.get("connected") is True and mode in ("LAN", "P2P", "relay"):
                return mode + (" (streaming)" if status.get("streaming") else " (connected)")
    except (OSError, ValueError, AttributeError, http.client.HTTPException):
        pass
    finally:
        conn.close()
    return "No confirmed route"


if __name__ == "__main__":
    print(route())
