#!/usr/bin/env bash
# shellcheck shell=bash
: "${src:?}" "${dest:?}" "${keepDays:?}" "${marker:?}"
umask 077
mkdir -p "$dest"
partial=$(mktemp -d "$dest/.partial.XXXXXXXX")
resume() {
  if [ -f "$marker" ]; then
    systemctl start soft-serve.service && rm -f "$marker"
  fi
}
cleanup() {
  resume || true
  rm -rf "$partial"
}
trap cleanup EXIT

link=()
if [ -d "$dest/latest" ]; then
  link=(--link-dest="$dest/latest")
fi

# Drain writers before copying both the SQLite database and the Git refs.
# Verification can run after clients reconnect.
if systemctl is-active --quiet soft-serve.service; then
  touch "$marker"
  systemctl stop soft-serve.service
fi
test -s "$src/soft-serve.db"
rsync -a "${link[@]}" --exclude='/soft-serve.db*' "$src/" "$partial/"
sqlite3 -readonly "$src/soft-serve.db" ".backup '$partial/soft-serve.db'"
resume

test "$(sqlite3 -readonly "$partial/soft-serve.db" 'PRAGMA integrity_check')" = ok
find "$partial" -type f -name HEAD -print0 >"$partial/.heads"
while IFS= read -r -d '' head; do
  repo=${head%/HEAD}
  if [ -d "$repo/objects" ]; then
    git -c safe.directory="$repo" --git-dir="$repo" fsck --full
  fi
done <"$partial/.heads"
rm "$partial/.heads"

# A second backup today must leave the previous good snapshot recoverable.
stamp=$(date +%F-%H%M%S)
mv -T "$partial" "$dest/$stamp"
ln -s "$stamp" "$partial"
mv -Tf "$partial" "$dest/latest"
cutoff=$(date -d "-$keepDays days" +%F)
for snap in "$dest"/????-??-?? "$dest"/????-??-??-??????; do
  name=${snap##*/}
  if [ -d "$snap" ] && [[ "${name:0:10}" < "$cutoff" ]]; then
    rm -rf "$snap"
  fi
done
