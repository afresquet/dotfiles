#!/usr/bin/env bash
set -euo pipefail
curl() {
  if [ "$published" = offline ]; then return 7; fi
  printf '%s' "$published"
}
export -f curl
export published=old
printf old | sha256sum | cut -d' ' -f1 >lock
check() {
  local rc=0
  "$1" "$2" lock || rc=$?
  test "$rc" = "$3"
}
check "$1" github:owner/repo 1
published=new
check "$1" github:owner/repo 0
rm lock
check "$1" github:owner/repo/main 0
published=offline
check "$1" github:owner/repo 1
check "$1" invalid 255
