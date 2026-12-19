#!/usr/bin/env bash
# Usage: notify.sh find <title> | issue <title> | close <title> <comment> | telegram <text>
# Issue commands use GH_TOKEN and GH_REPO. The issue body comes from stdin.
# Telegram is optional and delivery failures must not fail the workflow.
set -euo pipefail

find_issue() {
  # The search is fuzzy; match the title exactly.
  gh issue list --state open --search "in:title \"$1\"" --json number,title |
    TITLE=$1 jq -r 'map(select(.title == env.TITLE)) | .[0].number // empty'
}

case "${1:-}" in
  find) find_issue "$2" ;;
  issue)
    body=$(cat)
    n=$(find_issue "$2")
    if [ -n "$n" ]; then
      gh issue comment "$n" --body "$body" >/dev/null
      gh issue view "$n" --json url --jq .url
    else
      gh label create agent --color de7356 \
        --description "To be handled by an agent" >/dev/null 2>&1 || true
      gh issue create --title "$2" --body "$body" --label agent
    fi
    ;;
  close)
    n=$(find_issue "$2")
    if [ -n "$n" ]; then
      gh issue close "$n" --comment "$3"
    fi
    ;;
  telegram)
    if [ -z "${TELEGRAM_BOT_TOKEN:-}" ] || [ -z "${TELEGRAM_CHAT_ID:-}" ]; then
      echo "Telegram secrets not set, skipping"
      exit 0
    fi
    # Telegram caps a message at 4096 characters. Pass the token URL on stdin
    # so it never appears in ps/argv.
    text=$2
    curl -fsS --max-time 15 -K - \
      \
      --data-urlencode "chat_id=$TELEGRAM_CHAT_ID" \
      --data-urlencode "text=${text:0:4000}" <<<"url = \"https://api.telegram.org/bot$TELEGRAM_BOT_TOKEN/sendMessage\"" \
      >/dev/null || echo "::warning::Telegram notification failed"
    ;;
  *)
    sed -n '2,8p' "$0" >&2
    exit 2
    ;;
esac
