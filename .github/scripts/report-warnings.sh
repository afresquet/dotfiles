#!/usr/bin/env bash
# Usage: report-warnings.sh < warnings
# Hash the report so unchanged warnings don't generate repeat notifications.
set -euo pipefail

title="Evaluation warnings"
notify="$(dirname "$0")/notify.sh"
warnings=$(cat)
n=$("$notify" find "$title")

if [ -z "$warnings" ]; then
  echo "No evaluation warnings"
  if [ -n "$n" ]; then
    "$notify" close "$title" "No evaluation warnings as of $RUN_URL"
  fi
  exit 0
fi

hash=$(printf '%s' "$warnings" | sha256sum | cut -d' ' -f1)
if [ -n "$n" ]; then
  # Scan every github-actions-authored body/comment rather than just the last
  # comment, so replies from humans or the GitHub agent don't break dedup.
  last=$(gh issue view "$n" --json author,body,comments --jq '
    ([if .author.login == "github-actions" then .body else empty end]
      + [.comments[] | select(.author.login == "github-actions") | .body])
    | map(capture("warnings-hash: (?<h>[0-9a-f]{64})").h // empty)
    | last // ""' || true)
  if [ "$last" = "$hash" ]; then
    echo "Warnings unchanged since the last report on #$n"
    exit 0
  fi
fi

fence='```'
url=$(printf 'Run: %s\n\nEvaluation warnings on main:\n\n%s\n%s\n%s\n\n<!-- warnings-hash: %s -->\n' \
  "$RUN_URL" "$fence" "$warnings" "$fence" "$hash" | "$notify" issue "$title")
"$notify" telegram "$(printf '⚠️ Evaluation warnings on %s main\nRun: %s\nIssue: %s' "$GH_REPO" "$RUN_URL" "$url")"
