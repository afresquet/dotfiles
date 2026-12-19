#!/usr/bin/env bash
# Usage: eval-configs.sh [extra nix eval flags...] < matrix.json
# Evaluate separately to attribute warnings to hosts. Preserve indented
# continuations and strip store paths so identical warnings compare equal.
set -euo pipefail

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
: >"$tmp/all"
failed=()

while read -r row; do
  name=$(jq -r .name <<<"$row")
  installable=$(jq -r .installable <<<"$row")
  echo "### $name" >>"$tmp/all"
  if ! nix eval "$@" --raw "$installable.drvPath" 2>"$tmp/err" >/dev/null; then
    failed+=("$name")
    {
      echo "--- $name failed to evaluate:"
      cat "$tmp/err"
    } >&2
  fi
  cat "$tmp/err" >>"$tmp/all"
done < <(jq -c '.include[]')

awk '
  function flush() {
    if (cur != "") {
      if (!(cur in hosts)) order[++n] = cur
      hosts[cur] = hosts[cur] (hosts[cur] != "" ? ", " : "") name
      cur = ""
    }
  }
  /^### / { flush(); name = substr($0, 5); next }
  /^(evaluation warning|trace: warning):/ { flush(); cur = $0; next }
  cur != "" && /^[ \t]/ { cur = cur "\n" $0; next }
  { flush() }
  END {
    flush()
    for (i = 1; i <= n; i++) printf "%s\n  in: %s\n\n", order[i], hosts[order[i]]
  }
' "$tmp/all" | sed -E 's#/nix/store/[0-9a-z]{32}-source/##g'

if [ ${#failed[@]} -gt 0 ]; then
  echo "Failed to evaluate: ${failed[*]}" >&2
  exit 1
fi
