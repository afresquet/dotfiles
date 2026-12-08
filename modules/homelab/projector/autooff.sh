#!/system/bin/sh
# Turns the projector off from the Fire TV. Its firmware stubs out goToSleep,
# so CEC standby and the no-signal timer do nothing and a full shutdown is the
# only way off. The Fire TV remote's power button sends the LG power code, which
# is in the projector's IR wake table (so it turns it on) but unmapped while it
# runs (so it does nothing): shut down when it's held, and also once the Fire TV
# has been asleep for IDLE seconds.
# Started at boot by Termux:Boot over the projector's own ADB (localhost:5555).
IDLE=${IDLE:-120}
POWER_SCAN=00000408 # NEC address 0x04, command 0x08: LG TV power
FOCUS_MS=${FOCUS_MS:-450}
HOLD_MS=${HOLD_MS:-2000}

# One instance: replace whatever the last boot hook or a manual run left,
# including its IR listener (setsid makes the watcher a process group leader).
pidfile=/data/local/tmp/autooff.pid
if [ -f "$pidfile" ]; then
  old=$(cat "$pidfile")
  # /data/local/tmp persists across reboots; verify the PID still belongs to autooff.sh.
  if [ -n "$old" ] && [ "$old" != "$$" ] && grep -q "autooff.sh" "/proc/$old/cmdline" 2>/dev/null; then
    kill -- "-$old" 2>/dev/null || kill "$old" 2>/dev/null
  fi
fi
echo $$ >"$pidfile"
started=$(date +%s)

# logcat is gone after a shutdown, so leave the reason where the next boot can read it.
off() {
  log -t autooff "$1, shutting down"
  echo "$(date) $1" >/data/local/tmp/autooff.last
  svc power shutdown
  exit 0
}

ir=$(getevent -pl 2>/dev/null | grep -B1 '"sunxi-ir"' | sed -n 's|^add device [0-9]*: ||p')
if [ -n "$ir" ]; then
  # A tap sends the code once (and the remote drops taps closer than ~3 s);
  # holding repeats it every ~160 ms. So hold length picks the action: a short
  # hold runs the projector's auto focus (its own remote's focus key) when let
  # go, a long one turns it off, and a stray tap does nothing.
  first=0
  last=0
  press=/data/local/tmp/autooff.press
  getevent -lt "$ir" | while read -r line; do
    case $line in *MSC_SCAN*"$POWER_SCAN"*) ;; *) continue ;; esac
    # "[   65.486658] EV_MSC ..." -> milliseconds since boot
    t=${line%%]*}
    t=${t##*[ []}
    frac=${t#*.}
    ms=$((${t%.*} * 1000 + 1${frac%???} - 1000)) # "1" prefix: no octal on 0xx
    [ $((ms - last)) -gt 400 ] && first=$ms
    last=$ms
    # Focus on release, not while held, so the way to a long hold doesn't
    # focus: each repeat records its time, and a pending focus only fires if no
    # newer repeat came within 0.5 s, with the hold between FOCUS_MS and
    # HOLD_MS. (Killing the pending job instead takes the whole watcher down
    # in this mksh.)
    echo "$ms" >"$press"
    held=$((ms - first))
    if [ "$held" -ge "$FOCUS_MS" ] && [ "$held" -lt "$HOLD_MS" ]; then
      (
        sleep 0.5
        [ "$(cat "$press")" = "$ms" ] || exit 0
        log -t autooff "Fire TV power held briefly, auto focus"
        input keyevent KEYCODE_PRJ_AUTO_FOCUS
      ) &
    fi
    # The press that turned it on can't reach a booting system, but be safe.
    [ $(($(date +%s) - started)) -ge 30 ] || continue
    [ $((ms - first)) -ge "$HOLD_MS" ] && off "Fire TV power button held"
  done &
fi

since=0
while true; do
  focus=$(dumpsys window | grep -m1 mCurrentFocus)
  playback=$(dumpsys hdmi_control | grep 'device_type: 4 ')
  # Only while the HDMI input is on screen, never under the projector's own apps.
  # Playback devices report power_status 0 when on, 1 or 3 when (going) to standby.
  case $focus in
    *com.softwinner.awlivetv*) on_hdmi=1 ;;
    *) on_hdmi=0 ;;
  esac
  if [ "$on_hdmi" = 1 ] && [ -n "$playback" ] && ! echo "$playback" | grep -q 'power_status: 0'; then
    now=$(date +%s)
    [ "$since" = 0 ] && since=$now
    if [ $((now - since)) -ge "$IDLE" ]; then
      off "HDMI source asleep for ${IDLE}s"
    fi
  else
    since=0
  fi
  sleep 30
done
