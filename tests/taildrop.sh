#!/usr/bin/env bash
set -euo pipefail

script=$1
export HOME=$PWD/home
export TAILDROP_DOWNLOADS_DIR=$PWD/downloads
export TAILDROP_STAGING_DIR=$PWD/staging
export MOCK_INBOX=$PWD/inbox
export OPEN_LOG=$PWD/open.log
export NOTIFY_LOG=$PWD/notify.log

mkdir -p "$HOME" "$MOCK_INBOX" "$PWD/bin"
: >"$OPEN_LOG"
: >"$NOTIFY_LOG"

{
  printf '#!%s\n' "$BASH"
  cat <<'EOF'
set -euo pipefail
if [ "${MOCK_TAILSCALE_FAIL:-0}" = 1 ]; then
  echo "tailscaled unavailable" >&2
  exit 1
fi
test "$1" = file
test "$2" = get
test "$3" = --wait
test "$4" = --conflict=rename
target=$5
shopt -s nullglob dotglob
for f in "$MOCK_INBOX"/*; do
  mv -- "$f" "$target/"
done
EOF
} >"$PWD/bin/tailscale"

{
  printf '#!%s\n' "$BASH"
  cat <<'EOF'
set -euo pipefail
printf '%s\n' "$1" >>"$OPEN_LOG"
EOF
} >"$PWD/bin/xdg-open"

{
  printf '#!%s\n' "$BASH"
  cat <<'EOF'
set -euo pipefail
if [ "${MOCK_NOTIFY_FAIL:-0}" = 1 ]; then
  exit 1
fi
printf '%s\n' "$*" >>"$NOTIFY_LOG"
EOF
} >"$PWD/bin/notify-send"

chmod +x "$PWD/bin/tailscale" "$PWD/bin/xdg-open" "$PWD/bin/notify-send"
export PATH="$PWD/bin:$PATH"

wait_for_lines() {
  local file=$1 expected=$2 i=0
  while [ "$(wc -l <"$file")" -lt "$expected" ]; do
    i=$((i + 1))
    if [ "$i" -ge 50 ]; then
      echo "timed out waiting for $expected lines in $file (got $(wc -l <"$file"))" >&2
      exit 1
    fi
    sleep 0.05
  done
}

# 1. Desktop mode: single-URL files (.txt with CRLF/whitespace, extensionless, .url, .webloc with &amp;)
printf '\r\n  https://example.com/path?a=1&b=2  \r\n' >"$MOCK_INBOX/shared.txt"
printf 'http://localhost:8080/status\n' >"$MOCK_INBOX/link"
printf '[InternetShortcut]\r\nURL=https://nixos.org/manual\r\n' >"$MOCK_INBOX/site.url"
cat >"$MOCK_INBOX/mac.webloc" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0">
<dict>
  <key>URL</key>
  <string>https://example.org/search?q=nix&amp;page=2</string>
</dict>
</plist>
EOF

TAILDROP_OPEN_LINKS=1 TAILDROP_NOTIFY=1 bash -eu "$script" --once
wait_for_lines "$OPEN_LOG" 4

sort "$OPEN_LOG" >"$PWD/open.sorted"
cat >"$PWD/open.expected" <<'EOF'
http://localhost:8080/status
https://example.com/path?a=1&b=2
https://example.org/search?q=nix&page=2
https://nixos.org/manual
EOF
diff -u "$PWD/open.expected" "$PWD/open.sorted"
test "$(wc -l <"$NOTIFY_LOG")" -eq 4
test -z "$(ls -A "$TAILDROP_DOWNLOADS_DIR")"
test -z "$(ls -A "$TAILDROP_STAGING_DIR")"

# 2. Non-URL, unsafe scheme, multi-line, binary, and oversized files are saved to Downloads
printf 'file:///etc/passwd\n' >"$MOCK_INBOX/local.txt"
printf 'javascript:alert(1)\n' >"$MOCK_INBOX/xss.txt"
printf 'https://example.com\nsecond line\n' >"$MOCK_INBOX/notes.txt"
printf 'https://example.com\0' >"$MOCK_INBOX/binary.bin"
printf '%5000s' '' | tr ' ' a >"$MOCK_INBOX/large.txt"

TAILDROP_OPEN_LINKS=1 TAILDROP_NOTIFY=1 bash -eu "$script" --once

test "$(wc -l <"$OPEN_LOG")" -eq 4
for f in local.txt xss.txt notes.txt binary.bin large.txt; do
  test -f "$TAILDROP_DOWNLOADS_DIR/$f"
done

# 3. Headless mode (default): URL files are saved to Downloads without opening or notifying
notify_before=$(wc -l <"$NOTIFY_LOG")
printf 'https://example.com/headless\n' >"$MOCK_INBOX/headless-link.txt"
printf '[InternetShortcut]\nURL=https://nixos.org\n' >"$MOCK_INBOX/headless.url"

bash -eu "$script" --once

test "$(wc -l <"$OPEN_LOG")" -eq 4
test "$(wc -l <"$NOTIFY_LOG")" -eq "$notify_before"
test -f "$TAILDROP_DOWNLOADS_DIR/headless-link.txt"
test -f "$TAILDROP_DOWNLOADS_DIR/headless.url"

# 4. Name collisions rename without overwriting existing Downloads
printf 'original photo' >"$TAILDROP_DOWNLOADS_DIR/photo.jpg"
printf 'original readme' >"$TAILDROP_DOWNLOADS_DIR/README"
printf 'original env' >"$TAILDROP_DOWNLOADS_DIR/.env"

printf 'new photo' >"$MOCK_INBOX/photo.jpg"
printf 'new readme' >"$MOCK_INBOX/README"
printf 'new env' >"$MOCK_INBOX/.env"

TAILDROP_OPEN_LINKS=1 TAILDROP_NOTIFY=1 bash -eu "$script" --once

test "$(cat "$TAILDROP_DOWNLOADS_DIR/photo.jpg")" = "original photo"
test "$(cat "$TAILDROP_DOWNLOADS_DIR/photo (1).jpg")" = "new photo"
test "$(cat "$TAILDROP_DOWNLOADS_DIR/README")" = "original readme"
test "$(cat "$TAILDROP_DOWNLOADS_DIR/README (1)")" = "new readme"
test "$(cat "$TAILDROP_DOWNLOADS_DIR/.env")" = "original env"
test "$(cat "$TAILDROP_DOWNLOADS_DIR/.env (1)")" = "new env"

# 5. Stranded file in staging is processed even when inbox is empty; notify failure is non-fatal
printf 'stranded' >"$TAILDROP_STAGING_DIR/stranded.txt"
TAILDROP_OPEN_LINKS=1 TAILDROP_NOTIFY=1 MOCK_NOTIFY_FAIL=1 bash -eu "$script" --once
test "$(cat "$TAILDROP_DOWNLOADS_DIR/stranded.txt")" = "stranded"
test -z "$(ls -A "$TAILDROP_STAGING_DIR")"

# 6. Failure paths: tailscale error propagates, invalid flag exits 2
rc=0
MOCK_TAILSCALE_FAIL=1 bash -eu "$script" --once 2>/dev/null || rc=$?
test "$rc" -ne 0

rc=0
bash -eu "$script" --bogus 2>/dev/null || rc=$?
test "$rc" -eq 2
