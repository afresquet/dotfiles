#!/usr/bin/env bash
set -euo pipefail
export HOME=$PWD
git init -q -b main upstream
git -C upstream commit -qm initial --allow-empty
git clone -q upstream local
cd local
old=$(git rev-parse HEAD)
git -C ../upstream commit -qm next --allow-empty
new=$(git -C ../upstream rev-parse HEAD)
git switch -qc topic
bash -eu "$1"
test "$(git rev-parse HEAD)" = "$old"
git switch -q --detach
bash -eu "$1"
test "$(git rev-parse HEAD)" = "$old"
git switch -q main
touch untracked
bash -eu "$1"
test "$(git rev-parse HEAD)" = "$old"
rm untracked
mkdir .git/rebase-merge
bash -eu "$1"
test "$(git rev-parse HEAD)" = "$old"
rmdir .git/rebase-merge
bash -eu "$1"
test "$(git rev-parse HEAD)" = "$new"
git commit -qm local --allow-empty
local_tip=$(git rev-parse HEAD)
git -C ../upstream commit -qm remote --allow-empty
bash -eu "$1"
test "$(git rev-parse HEAD)" = "$local_tip"
