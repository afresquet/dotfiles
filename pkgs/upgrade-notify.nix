{ pkgs, lib, ... }:
pkgs.writeShellApplication {
  name = "upgrade-notify";
  runtimeInputs =
    with pkgs;
    [ coreutils ]
    ++ lib.optionals stdenv.hostPlatform.isLinux [
      libnotify
      util-linux
    ];
  text = ''
    # Usage: upgrade-notify start|stop <title> <log command> [<finished body>]
    #
    # For a oneshot unit's ExecStartPre/ExecStopPost; systemd sets
    # SERVICE_RESULT for the latter. Sends a desktop notification when
    # NOTIFY_DESKTOP=1: from a user unit directly, or from a system unit (root,
    # outside any session) on $NOTIFY_USER's session bus.
    phase=$1 title=$2 log=$3 finished=''${4:-}

    desktop() {
      [ "''${NOTIFY_DESKTOP:-}" = 1 ] || return 0
      local run=()
      if [ "$(id -u)" -eq 0 ]; then
        local user bus
        user=''${NOTIFY_USER:?NOTIFY_USER must be set when run as root}
        bus="/run/user/$(id -u "$user")/bus"
        # Nobody logged in (e.g. a catch-up run at boot): nothing to notify.
        [ -S "$bus" ] || return 0
        run=(runuser -u "$user" -- env DBUS_SESSION_BUS_ADDRESS="unix:path=$bus")
      fi
      "''${run[@]}" ${
        if pkgs.stdenv.hostPlatform.isLinux then lib.getExe pkgs.libnotify else "notify-send"
      } --app-name="$title" --icon=system-software-update "$@"
    }

    case "$phase" in
      start)
        desktop "$title started" || true
        ;;
      stop)
        # ExecStopPost also runs when ExecCondition skips the unit (the
        # auto-upgrade gates' "nothing new"); there was no start to report.
        if [ "''${SERVICE_RESULT:-}" = exec-condition ]; then
          exit 0
        elif [ "''${SERVICE_RESULT:-}" = success ]; then
          desktop "$title finished" "$finished" || true
        else
          desktop --urgency=critical "$title failed" "$log" || true
        fi
        ;;
      *)
        echo "usage: upgrade-notify start|stop <title> <log command> [<finished body>]" >&2
        exit 2
        ;;
    esac
  '';
}
