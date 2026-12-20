#!/usr/bin/env bash
set -euo pipefail
shopt -s nullglob dotglob

once=0
case "${1:-}" in
  "") ;;
  --once) once=1 ;;
  *)
    echo "usage: taildrop-receive [--once]" >&2
    exit 2
    ;;
esac

downloads_dir="${TAILDROP_DOWNLOADS_DIR:-${XDG_DOWNLOAD_DIR:-$HOME/Downloads}}"
staging_dir="${TAILDROP_STAGING_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}/taildrop-incoming}"
open_links="${TAILDROP_OPEN_LINKS:-0}"
notify_enabled="${TAILDROP_NOTIFY:-0}"

is_http_url() {
  [[ $1 =~ ^https?://[^[:space:][:cntrl:]/]+([^[:space:][:cntrl:]]*)?$ ]]
}

trim() {
  local s=$1
  s="${s#"${s%%[![:space:]]*}"}"
  s="${s%"${s##*[![:space:]]}"}"
  printf '%s' "$s"
}

extract_url() {
  local file=$1
  [ -f "$file" ] && [ ! -L "$file" ] || return 1

  local size
  size=$(wc -c <"$file")
  [ "$size" -gt 0 ] && [ "$size" -le 4096 ] || return 1

  # Reject binary files containing NUL bytes before reading into shell variables.
  local nul_count
  nul_count=$(tr -dc '\0' <"$file" | wc -c)
  [ "$nul_count" -eq 0 ] || return 1

  local name="${file##*/}"
  local lower="${name,,}"

  if [[ $lower == *.url ]]; then
    local line trimmed url="" count=0
    while IFS= read -r line || [ -n "$line" ]; do
      trimmed=$(trim "${line%$'\r'}")
      if [[ $trimmed =~ ^[Uu][Rr][Ll][[:space:]]*=[[:space:]]*(.+)$ ]]; then
        url="${BASH_REMATCH[1]}"
        count=$((count + 1))
      fi
    done <"$file"
    if [ "$count" -eq 1 ] && is_http_url "$url"; then
      printf '%s\n' "$url"
      return 0
    fi
  fi

  if [[ $lower == *.webloc ]]; then
    local content url
    content=$(tr -d '\r\n' <"$file")
    if [[ $content =~ \<key\>URL\</key\>[[:space:]]*\<string\>([^<]+)\</string\> ]]; then
      url=$(printf '%s' "${BASH_REMATCH[1]}" | sed 's/&amp;/\&/g')
      if is_http_url "$url"; then
        printf '%s\n' "$url"
        return 0
      fi
    fi
    return 1
  fi

  # Plain text file containing only a single http(s) URL (ignoring blank lines and surrounding whitespace).
  local line trimmed url="" count=0
  while IFS= read -r line || [ -n "$line" ]; do
    trimmed=$(trim "${line%$'\r'}")
    [ -n "$trimmed" ] || continue
    url="$trimmed"
    count=$((count + 1))
    [ "$count" -le 1 ] || return 1
  done <"$file"

  if [ "$count" -eq 1 ] && is_http_url "$url"; then
    printf '%s\n' "$url"
    return 0
  fi
  return 1
}

unique_dest() {
  local dir=$1 name=$2
  local candidate="$dir/$name"
  if [ ! -e "$candidate" ] && [ ! -L "$candidate" ]; then
    printf '%s\n' "$candidate"
    return 0
  fi

  local stem ext
  if [[ $name == ?*.* ]]; then
    stem="${name%.*}"
    ext=".${name##*.}"
  else
    stem="$name"
    ext=""
  fi

  local n=1
  while true; do
    candidate="$dir/$stem ($n)$ext"
    if [ ! -e "$candidate" ] && [ ! -L "$candidate" ]; then
      printf '%s\n' "$candidate"
      return 0
    fi
    n=$((n + 1))
  done
}

notify() {
  [ "$notify_enabled" = 1 ] || return 0
  notify-send --app-name=Taildrop "$@" || true
}

handle_file() {
  local file=$1 url dest dest_name
  if [ "$open_links" = 1 ] && url=$(extract_url "$file"); then
    xdg-open "$url" </dev/null >/dev/null 2>&1 &
    rm -f -- "$file"
    notify --icon=network-transmit-receive -- "Taildrop opened link" "$url"
  else
    dest=$(unique_dest "$downloads_dir" "${file##*/}")
    mv -- "$file" "$dest"
    dest_name="${dest##*/}"
    notify --icon=folder-download -- "Taildrop received" "$dest_name"
  fi
}

process_staging() {
  local file
  for file in "$staging_dir"/*; do
    handle_file "$file"
  done
}

mkdir -p -- "$downloads_dir" "$staging_dir"
process_staging

while true; do
  tailscale file get --wait --conflict=rename "$staging_dir"
  process_staging
  if [ "$once" = 1 ]; then
    break
  fi
done
