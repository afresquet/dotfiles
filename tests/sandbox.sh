#!/usr/bin/env bash
set -euo pipefail

launcher=$1
export TMPDIR="$PWD/temp" SANDBOX_RUNNER="$PWD/runner"
mkdir "$TMPDIR" "test project"
echo original >"test project/.hidden"
ln -s /etc/passwd "test project/link"
printf '#!%s\n' "$BASH" >runner
cat >>runner <<'RUNNER'
set -euo pipefail
case "$SANDBOX_HYPERVISOR" in
  qemu) [[ $* == '-drive file=input.tar,format=raw,if=none,id=input,readonly=on -device virtio-blk-device,drive=input' ]] ;;
  vfkit) [[ $* == '--device virtio-blk,path=input.tar,readonly' ]] ;;
esac
echo "$PWD" >"$TMPDIR/session"
if [[ $TEST_INPUT == empty ]]; then
  [[ -z $(tar -tf input.tar) ]]
else
  tar -xf input.tar
  [[ -L link && $(cat .hidden) == original ]]
  echo changed >.hidden
fi
exit "${TEST_EXIT:-0}"
RUNNER
chmod +x runner
export SANDBOX_HYPERVISOR
for SANDBOX_HYPERVISOR in qemu vfkit; do
  TEST_INPUT=empty bash "$launcher"
  [[ ! -e $(cat "$TMPDIR/session") ]]
  TEST_INPUT=copy bash "$launcher" --share "test project"
  [[ ! -e $(cat "$TMPDIR/session") && $(cat "test project/.hidden") == original ]]
  status=0
  TEST_INPUT=empty TEST_EXIT=42 bash "$launcher" || status=$?
  [[ $status == 42 && ! -e $(cat "$TMPDIR/session") ]]
done
for arg in --internet --share --device; do
  status=0
  bash "$launcher" "$arg" missing || status=$?
  [[ $status == 2 ]]
done
