#!/usr/bin/env bash
# Usage: cachix-push.sh [--dry-run] <cache> <substituter>... < <store paths>
#
# Pushes the closure of the store paths read from stdin, one per line, to the
# Cachix cache <cache>, leaving out every path one of the target machine's own
# <substituter>s already serves (build-matrix.sh evaluates them per
# configuration): that machine downloads those from there, and copies of the
# Pi's kernel and firmware (nixos-raspberrypi) or of nix-community's packages
# would otherwise fill the free plan's 5 GB. A path only another host's cache has is still pushed, so
# the Macs, which lack nix-community, get it from <cache>.
#
# `cachix push` always pushes a whole closure, leaving out only what the
# cache itself or cache.nixos.org has, so the filtered paths go through
# `.#cachix-omit-deps` (pkgs/cachix-omit-deps) one by one. Needs
# CACHIX_AUTH_TOKEN, except with --dry-run, which prints the paths it would
# push instead.
#
# The paths come on stdin rather than as arguments because, after a failed
# build, build.yml passes every output it did build, which can outgrow the
# argument list.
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

# "<path> <nar size>" per line.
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
