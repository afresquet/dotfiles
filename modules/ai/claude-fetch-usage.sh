#!/usr/bin/env bash
ATTEMPT_FILE="$CACHE_DIR/attempt"
LOCK_DIR="$CACHE_DIR/lock"
# Hooks call this on every tool use, from every session; only hit the
# API once per minute, whether or not the last attempt succeeded.
USAGE_TTL=60

age() {
  echo $(($(date -u +%s) - $(stat -c %Y "$1" 2>/dev/null || echo 0)))
}

if [ -f "$ATTEMPT_FILE" ] && [ "$(age "$ATTEMPT_FILE")" -lt "$USAGE_TTL" ]; then
  exit 0
fi

if [ -d "$LOCK_DIR" ] && [ "$(age "$LOCK_DIR")" -ge 30 ]; then
  rmdir "$LOCK_DIR" 2>/dev/null || true
fi
mkdir "$LOCK_DIR" 2>/dev/null || exit 0
trap 'rmdir "$LOCK_DIR" 2>/dev/null || true' EXIT
touch "$ATTEMPT_FILE"
rm -f "$CACHE_DIR/token"

creds=""
if [ -f "$HOME/.claude/.credentials.json" ]; then
  creds=$(cat "$HOME/.claude/.credentials.json")
elif [ -x /usr/bin/security ]; then
  creds=$(/usr/bin/security find-generic-password -s "Claude Code-credentials" -w 2>/dev/null || true)
fi
token=$(jq -r '.claudeAiOauth.accessToken // empty' <<<"$creds" 2>/dev/null || true)
if [ -z "$token" ]; then
  exit 0
fi

# Pass the bearer token via stdin so it isn't visible in ps/argv.
usage_json=$(curl -s -m 3 -K - \
  \
  -H "accept: application/json" \
  -H "anthropic-beta: oauth-2025-04-20" \
  -H "user-agent: claude-code/2.1.11" \
  "https://api.anthropic.com/oauth/usage" <<<"header = \"authorization: Bearer $token\"" 2>/dev/null || true)

if [ -z "$usage_json" ]; then
  exit 0
fi

five_h_raw=$(printf '%s' "$usage_json" | jq -r '.five_hour.utilization // empty' 2>/dev/null || true)
seven_d_raw=$(printf '%s' "$usage_json" | jq -r '.seven_day.utilization // empty' 2>/dev/null || true)
five_h_reset=$(printf '%s' "$usage_json" | jq -r '.five_hour.resets_at // ""' 2>/dev/null || true)
seven_d_reset=$(printf '%s' "$usage_json" | jq -r '.seven_day.resets_at // ""' 2>/dev/null || true)
fable=$(printf '%s' "$usage_json" | jq -r 'first(.limits[]? | select(.kind == "weekly_scoped" and .scope.model.display_name == "Fable") | .percent) // empty' 2>/dev/null || true)

if [ -n "$five_h_raw" ] && [ -n "$seven_d_raw" ]; then
  five_h=$(printf "%.0f" "$five_h_raw")
  seven_d=$(printf "%.0f" "$seven_d_raw")
  printf '%s\n%s\n%s\n%s\n%s\n' "$five_h" "$seven_d" "$five_h_reset" "$seven_d_reset" "$fable" >"$CACHE_FILE.tmp"
  mv -f "$CACHE_FILE.tmp" "$CACHE_FILE"
fi
