#!/usr/bin/env bash
set -euo pipefail
export src=$PWD/source dest=$PWD/backups keepDays=30 marker=$PWD/restart
mkdir -p "$src" "$dest/2000-01-01"
git init -q -b main repo
git -C repo commit -qm initial --allow-empty
git clone -q --bare repo "$src/project.git"
sqlite3 "$src/soft-serve.db" 'CREATE TABLE entries (id INTEGER); INSERT INTO entries VALUES (42);'
systemctl() {
  case "$1" in
    is-active) test ! -f stopped ;;
    stop) touch stopped ;;
    start) rm -f stopped ;;
    *) exit 1 ;;
  esac
}
export -f systemctl
bash -euo pipefail "$1"
test ! -e stopped
test ! -d "$dest/2000-01-01"
test "$(sqlite3 "$dest/latest/soft-serve.db" 'SELECT id FROM entries')" = 42
git clone -q "$dest/latest/project.git" restored
test "$(git -C restored rev-parse HEAD)" = "$(git -C repo rev-parse HEAD)"
first=$(readlink "$dest/latest")
mv "$src/soft-serve.db" saved
if bash -euo pipefail "$1"; then exit 1; fi
test ! -e stopped
test "$(readlink "$dest/latest")" = "$first"
mv saved "$src/soft-serve.db"
echo corrupt >"$src/project.git/refs/heads/broken"
if bash -euo pipefail "$1" >verification.log 2>&1; then exit 1; fi
grep -q broken verification.log
test "$(readlink "$dest/latest")" = "$first"
test ! -e stopped
