#!/usr/bin/env bash
set -euo pipefail
umask 077
data="$HOME/.local/share/ha-furbo/data"
unit=furbo.service
mode=${1:-}

case "$mode" in
  route)
    exec podman exec furbo-bridge python -B /local/route.py
    ;;
  build | pair | serve) ;;
  *)
    echo "Usage: furbo-bridge build | pair | serve | route" >&2
    exit 2
    ;;
esac
if [[ $mode != build && ! -r $FURBO_CREDENTIALS ]]; then
  echo "Missing readable agenix secret furbo-bridge" >&2
  exit 1
fi
if [[ $mode != build ]] && systemctl --user is-active --quiet furbo-bridge.service; then
  echo "Stop the old imperative bridge first" >&2
  exit 1
fi
if ! podman image exists "$FURBO_IMAGE"; then
  podman build --http-proxy=false --layers=false -t "$FURBO_IMAGE" "$FURBO_CONTEXT"
fi
if [[ $mode == build ]]; then exit 0; fi
install -d -m 0700 "$data"
credentials=$(realpath "$FURBO_CREDENTIALS")
args=(
  run --rm --name furbo-bridge --pull=never --network=pasta
  --read-only --read-only-tmpfs=false --tmpfs "/tmp:rw,noexec,nosuid,nodev,size=24m,mode=1777"
  --log-driver=none --cap-drop=all --security-opt=no-new-privileges
  --http-proxy=false --ulimit core=0:0 --pids-limit=120 --memory=384m
  -e PYTHONDONTWRITEBYTECODE=1 -e PYTHONPATH=/app
  -v "$data:/data:rw" -v "$FURBO_CODE:/local:ro" -v "$credentials:/run/furbo.json:ro"
)
if [[ $mode == pair ]]; then
  if [[ ! -t 0 ]] || systemctl --user is-active --quiet "$unit"; then
    echo "Pair interactively with furbo.service stopped" >&2
    exit 1
  fi
  podman "${args[@]}" -it "$FURBO_IMAGE" python -B /local/pair.py
  systemctl --user start "$unit"
else
  [[ -s "$data/furbo_session.json" ]] || exit 1
  exec podman "${args[@]}" -p 127.0.0.1:8791:8791/tcp -p 127.0.0.1:8554:8554/tcp \
    "$FURBO_IMAGE" python -B /local/server.py
fi
