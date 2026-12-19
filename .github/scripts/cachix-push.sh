#!/usr/bin/env bash
# Usage: cachix-push.sh [--dry-run] <cache> <substituter>... < <store paths>
# Skip paths already available to this host. Standard Cachix pushes pull
# dependencies back in, so use the patched client for the filtered list.
# Read paths on stdin because partial builds can exceed the argument limit.
# Only a real push needs CACHIX_AUTH_TOKEN.
set -euo pipefail

dry_run=false
if [ "${1:-}" = --dry-run ]; then
  dry_run=true
  shift
fi
cache=$1
substituters=("${@:2}")
if [ ${#substituters[@]} -eq 0 ]; then
  echo "no substituters given" >&2
  exit 1
fi

paths=$(grep . || true)
if [ -z "$paths" ]; then
  echo "no store paths given" >&2
  exit 1
fi

closure=$(nix path-info --stdin --recursive --size <<<"$paths" | awk '{ print $1, $2 }')
missing=$(cut -d' ' -f1 <<<"$closure")
for url in "${substituters[@]}"; do
  [ "$url" = "https://$cache.cachix.org" ] && continue
  [ -z "$missing" ] && break
  before=$(grep -c . <<<"$missing" || true)
  if next=$(xargs -r nix-store --store "$url" --check-validity --print-invalid <<<"$missing"); then
    missing=$next
    echo "$url: $((before - $(grep -c . <<<"$missing" || true))) paths"
  else
    echo "::warning::Couldn't query $url, keeping remaining paths to push" >&2
  fi
done

awk '
  NR == FNR { if ($1 != "") push[$1]; next }
  $1 in push { n++; size += $2; next }
  { skipped++; skippedSize += $2 }
  END {
    printf "Skipping %d paths (%d MB) other caches serve, pushing %d (%d MB)\n",
      skipped, skippedSize / 1e6, n, size / 1e6
  }
' <(printf '%s\n' "$missing") <(printf '%s\n' "$closure")

if [ -z "$missing" ]; then
  exit 0
elif $dry_run; then
  printf '%s\n' "$missing"
else
  printf '%s\n' "$missing" | nix run .#cachix-omit-deps -- push --omit-deps "$cache"
fi
