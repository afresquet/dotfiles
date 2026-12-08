#!/system/bin/sh
# Force-stops the app on screen when the Fire TV remote's Back button is held
# for HOLD_MS: the remote has no way to quit an app, and Home only backgrounds
# it. Run on the Fire TV as the shell user (which can read /dev/input and
# force-stop apps); the Pi's watchdog starts it over network ADB.
HOLD_MS=${HOLD_MS:-3000}

# One instance: replace whatever the last watchdog run left, including its
# getevent (setsid makes this a process group leader).
pidfile=/data/local/tmp/backkill.pid
if [ -f "$pidfile" ]; then
  old=$(cat "$pidfile")
  # /data/local/tmp persists across reboots; verify the PID still belongs to backkill.sh.
  if [ -n "$old" ] && [ "$old" != "$$" ] && grep -q "backkill.sh" "/proc/$old/cmdline" 2>/dev/null; then
    kill -- "-$old" 2>/dev/null || kill "$old" 2>/dev/null
  fi
fi
echo $$ >"$pidfile"

# Each press records its id; a pending kill only fires if that press is still
# the latest one and hasn't been released. (Killing the pending job instead
# takes the whole watcher down in mksh.)
press=/data/local/tmp/backkill.press
n=0
# Every input device rather than the remote's node: the remote's event number
# changes when it reconnects after the Fire TV sleeps, and getevent with no
# device picks up new ones.
getevent -l | while read -r line; do
  case $line in
    *KEY_BACK*DOWN*)
      n=$((n + 1))
      id="$$-$n"
      echo "$id" >"$press"
      (
        sleep "$((HOLD_MS / 1000)).$((HOLD_MS % 1000 / 100))"
        [ "$(cat "$press")" = "$id" ] || exit 0
        focus=$(dumpsys window | grep -m1 mCurrentFocus)
        app=${focus#* u0 }
        app=${app%%/*}
        case $app in
          # The home screen and system UI aren't apps to quit.
          com.amazon.tv.launcher | com.android.systemui | *mCurrentFocus* | '') exit 0 ;;
        esac
        log -t backkill "Back held, force-stopping $app"
        am force-stop "$app"
      ) &
      ;;
    *KEY_BACK*UP*) echo up >"$press" ;;
  esac
done
