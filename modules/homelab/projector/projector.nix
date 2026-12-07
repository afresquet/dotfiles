# Keeps the living-room projector's Fire TV remote watcher (autooff.sh: auto
# focus on a short hold of the Fire TV power button, shutdown on a long one or
# when the Fire TV sleeps) running. The projector starts it at boot from
# Termux:Boot over its own ADB (termux-setup.sh, run once in Termux), but that
# hook gives up after five minutes, so any ADB hiccup at boot leaves the remote
# dead until the next reboot. This timer repairs it from the Pi over network ADB.
{ self, ... }:
{
  flake.modules.nixos.projector =
    {
      lib,
      config,
      pkgs,
      ...
    }:
    let
      remote = "/data/local/tmp/autooff.sh";
      watchdog = pkgs.writeShellApplication {
        name = "projector-watchdog";
        runtimeInputs = [
          pkgs.android-tools
          # The reachability probe's `timeout … bash -c`: a unit's PATH has no bash.
          pkgs.bash
          pkgs.coreutils
        ];
        text = ''
          target=${config.projector.address}:5555
          # Its own adb server, so a run never touches one started by hand.
          export ANDROID_ADB_SERVER_PORT=5038
          trap 'adb kill-server >/dev/null 2>&1 || true' EXIT

          # The projector powers fully off (autooff.sh), so an unreachable one is fine.
          if ! timeout 5 bash -c "</dev/tcp/''${target%:*}/''${target#*:}" 2>/dev/null; then
            echo "$target unreachable, projector off"
            exit 0
          fi

          connect() {
            adb disconnect "$target" >/dev/null 2>&1 || true
            adb connect "$target" >/dev/null 2>&1 || true
            for _ in $(seq 1 15); do
              [ "$(adb -s "$target" get-state 2>/dev/null)" = device ] && return 0
              sleep 2
            done
            echo "ADB on $target: $(adb -s "$target" get-state 2>&1)" >&2
            echo "If unauthorized: approve this machine's key on the projector (Always allow); revoking authorizations there also locks out its own Termux hook." >&2
            exit 1
          }
          on() { adb -s "$target" shell "$@" | tr -d '\r'; }
          # Exact match: `pgrep -f` also finds the `sh -c` adb runs it in.
          running() { adb -s "$target" shell "ps -A -o ARGS | grep -qx 'sh ${remote}'"; }
          connect

          # The projector's "wifi ADB" switch turns on wireless debugging, which
          # moves port 5555 to TLS with paired keys only: the Termux hook's plain
          # ADB is refused. Changing it restarts adbd.
          if [ "$(on getprop persist.adb.tls_server.enable)" = 1 ]; then
            echo "turning off TLS-only ADB"
            on setprop persist.adb.tls_server.enable 0 || true
            sleep 5
            connect
          fi
          # Approved keys otherwise expire after 7 days without a connection.
          if [ "$(on settings get global adb_allowed_connection_time)" != 0 ]; then
            on settings put global adb_allowed_connection_time 0
          fi
          # Network ADB comes back on boot from persist.adb.tcp.port, but without
          # service.adb.tcp.port SystemUI treats the approval prompt as USB and
          # closes it at once for lack of a cable, so a new key can't be
          # approved. Restarting adbd in TCP mode sets it, and kills the watcher
          # (adbd's processes go with it), so this comes before the check below.
          if [ "$(on getprop service.adb.tcp.port)" != 5555 ]; then
            echo "restarting adbd in TCP mode"
            adb -s "$target" tcpip 5555 >/dev/null || true
            sleep 5
            connect
          fi

          restart=
          if [ "$(on sha256sum ${remote} 2>/dev/null | cut -d' ' -f1)" != "$(sha256sum < ${./autooff.sh} | cut -d' ' -f1)" ]; then
            echo "installing autooff.sh"
            adb -s "$target" push ${./autooff.sh} ${remote} >/dev/null
            on chmod 666 ${remote}
            restart=1
          fi
          if [ -n "$restart" ] || ! running; then
            echo "starting autooff.sh"
            # It kills the instance its pidfile names before taking over.
            on "setsid nohup sh ${remote} </dev/null >/dev/null 2>&1 &"
            sleep 3
            running || {
              echo "autooff.sh did not stay up" >&2
              exit 1
            }
          fi
        '';
      };
    in
    {
      imports = [
        self.modules.nixos.primary-user
        self.modules.nixos.monitoring-options
      ];

      options.projector.address = lib.mkOption {
        type = lib.types.str;
        example = "192.168.0.201";
        description = "The projector's LAN address (reserve it in the router's DHCP).";
      };

      config = {
        systemd.services.projector-watchdog = {
          description = "Keep the projector's Fire TV remote watcher running";
          after = [ "network-online.target" ];
          wants = [ "network-online.target" ];
          serviceConfig = {
            Type = "oneshot";
            ExecStart = lib.getExe watchdog;
            # The primary user's ADB key (~/.android/adbkey) is the one the
            # projector trusts.
            User = config.system.primaryUser;
          };
        };
        systemd.timers.projector-watchdog = {
          wantedBy = [ "timers.target" ];
          timerConfig = {
            OnBootSec = "2min";
            OnUnitActiveSec = "5min";
          };
        };

        # A run that can't reach adbd (key revoked) or start the watcher leaves
        # the unit failed until the next one succeeds.
        monitoring.alerts.projector-watchdog = {
          title = "Projector remote watcher broken";
          expr = ''systemd_unit_state{name="projector-watchdog.service",state="failed"} == 1'';
          for = "15m";
          description = "The Pi can't keep autooff.sh running on the projector, so the Fire TV power button won't focus or turn it off. Check `journalctl -u projector-watchdog` on the Pi.";
        };
      };
    };
}
