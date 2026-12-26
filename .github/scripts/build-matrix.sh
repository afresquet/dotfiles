#!/usr/bin/env bash
# Usage: build-matrix.sh [--changed-since REV] [extra nix eval flags...]
# Give each closure its own native runner for disk space. Home Manager
# uses the host daemon's substituters, so it inherits the host's cache list.
set -euo pipefail

base=""
if [ "${1:-}" = --changed-since ]; then
  base=$2
  shift 2
fi

systems='cs: builtins.mapAttrs (_: c: c.pkgs.stdenv.hostPlatform.system) cs'
drvs() {
  local attr
  case $2 in
    home) attr=activationPackage ;;
    *) attr=config.system.build.toplevel ;;
  esac
  nix eval "${@:3}" --json "$1#$2Configurations" \
    --apply "cs: builtins.mapAttrs (_: c: c.$attr.drvPath) cs"
}

matrix=$(jq -cn \
  --argjson nixos "$(nix eval "$@" --json .#nixosConfigurations --apply "$systems")" \
  --argjson darwin "$(nix eval "$@" --json .#darwinConfigurations --apply "$systems")" \
  --argjson home "$(nix eval "$@" --json .#homeConfigurations --apply "$systems")" \
  --argjson caches "$(nix eval "$@" --json .#lib.ciCaches.hosts)" \
  '
  def runner:
    { "x86_64-linux": "ubuntu-24.04",
      "aarch64-linux": "ubuntu-24.04-arm",
      "aarch64-darwin": "macos-latest" }[.]
    // error("no runner for \(.)");
  def entries($kind; $attr):
    to_entries | map({
      name: "\($kind) \(.key)",
      kind: $kind,
      config: .key,
      runner: (.value | runner),
      installable: ".#\($kind)Configurations.\"\(.key)\".\($attr)",
      substituters: ($caches[.key | split("@") | last] // error("missing caches for \(.key)"))
    } + (if $kind == "darwin" then {
      guest: ".#darwinConfigurations.\"\(.key)\".config.system.build.sandboxGuest"
    } else {} end));
  { include:
      (($nixos | entries("nixos"; "config.system.build.toplevel"))
    + ($darwin | entries("darwin"; "config.system.build.toplevel"))
    + ($home | entries("home"; "activationPackage"))) }
  ')

# Runner setup and matrix fixes can unblock builds even when their drvPaths match.
if [ -z "$base" ] || ! git diff --quiet "$base" -- .github/actions/setup-nix .github/scripts/build-matrix.sh; then
  echo "$matrix"
  exit 0
fi

tmp=$(mktemp -d)
cleanup() {
  git worktree remove --force "$tmp/base" 2>/dev/null || true
  rm -rf "$tmp"
}
trap cleanup EXIT

# Missing or failing at REV: every configuration of that kind counts as
# changed (an empty set never matches HEAD's drvPath).
old='{}'
new='{}'
if git worktree add --quiet --detach "$tmp/base" "$base" >&2; then
  for kind in nixos darwin home; do
    o=$(drvs "$tmp/base" "$kind" "$@") || o='{}'
    n=$(drvs . "$kind" "$@")
    old=$(jq -c --arg k "$kind" --argjson v "$o" '. + {($k): $v}' <<<"$old")
    new=$(jq -c --arg k "$kind" --argjson v "$n" '. + {($k): $v}' <<<"$new")
  done
else
  echo "build-matrix: can't check out $base, listing everything" >&2
fi

jq -c --argjson old "$old" --argjson new "$new" '
  .include |= map(select($old[.kind][.config] == null
    or $old[.kind][.config] != $new[.kind][.config]))
' <<<"$matrix"
