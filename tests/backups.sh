#!/usr/bin/env bash
set -euo pipefail

export HOME="$PWD/home"
mkdir "$HOME" repo source restored
for config in "$@"; do
  borgmatic -c "$config" config validate
done

# Replace SSH with the receiver's forced command, retaining Borg's actual protocol.
export REPO="$PWD/repo"
cat >transport <<EOF2
#!$(command -v bash)
cd "\$REPO" || exit 1
exec borg serve --restrict-to-repository . --storage-quota 20G
EOF2
chmod +x transport
echo fixture >source/configuration.yaml
sqlite3 source/history.db "create table history (v); insert into history values (42);"
jq --arg root "$PWD" '
  .ssh_command = ($root + "/transport") |
  .encryption_passcommand = "echo fixture" |
  .source_directories = [$root + "/source"] |
  .sqlite_databases[0].path = ($root + "/source/history.db") |
  .exclude_patterns = [$root + "/source/history.db*"] |
  .retries = 0
' "$1" >fixture.yaml
borgmatic -c fixture.yaml repo-create --encryption repokey-blake2
borgmatic -c fixture.yaml key export --repository mini --path "$PWD/recovery.key"
test -s recovery.key
borgmatic -c fixture.yaml create
borgmatic -c fixture.yaml check
borgmatic -c fixture.yaml extract --archive latest --destination restored
cmp source/configuration.yaml "restored$PWD/source/configuration.yaml"
test ! -e "restored$PWD/source/history.db"
dump=$(find restored -type f -name home-assistant -print -quit)
sqlite3 recovered.db <"$dump"
test "$(sqlite3 recovered.db 'select v from history')" = 42

export BORG_RSH="$PWD/transport" BORG_PASSPHRASE=fixture
if borg init --encryption repokey-blake2 ssh://borg-dad@fixture:2222/./../other >log 2>&1; then
  exit 1
fi
grep -i 'not allowed\|not authorized\|PathNotAllowed' log
test ! -e other
