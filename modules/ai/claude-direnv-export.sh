#!/usr/bin/env bash
input=$(cat)
dir=$(jq -r '.new_cwd // .cwd // empty' <<<"$input")
if [ -n "${CLAUDE_ENV_FILE:-}" ] && [ -n "$dir" ] && cd "$dir"; then
  direnv export bash >>"$CLAUDE_ENV_FILE" 2>/dev/null || true
fi
