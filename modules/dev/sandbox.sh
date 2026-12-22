#!/usr/bin/env bash
set -euo pipefail

if [[ $# == 0 ]]; then
  source_args=(--files-from=/dev/null)
elif [[ $# == 2 && $1 == --share && -d $2 ]]; then
  source_args=(-C "$2" .)
else
  echo "Usage: sandbox [--share DIRECTORY]" >&2
  exit 2
fi

# Never forward arbitrary arguments to the hypervisor or mount the source.
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
tar --create --file="$work/input.tar" "${source_args[@]}"
cd "$work"
case "$SANDBOX_HYPERVISOR" in
  qemu)
    "$SANDBOX_RUNNER" -drive file=input.tar,format=raw,if=none,id=input,readonly=on \
      -device virtio-blk-device,drive=input
    ;;
  vfkit)
    "$SANDBOX_RUNNER" --device virtio-blk,path=input.tar,readonly
    ;;
  *) exit 2 ;;
esac
