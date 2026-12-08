# Keeps the living room's Fire TV remote watchers running, one script on each
# device, started as its shell user over network ADB:
# - on the projector, autooff.sh: auto focus on a short hold of the Fire TV
#   power button, shutdown on a long one or when the Fire TV sleeps. Termux:Boot
#   also starts it at boot (termux-setup.sh, run once in Termux), but that hook
#   gives up after five minutes, so any ADB hiccup at boot left the remote dead
#   until the next reboot;
# - on the Fire TV, backkill.sh: holding Back force-stops the app on screen. It
#   has no boot hook, so it's down after a Fire TV reboot until the next run.
# A timer on the Pi checks both and repairs whatever is missing.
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
      devices = {
        projector = {
          inherit (config.projector) address;
          script = ./autooff.sh;
          description = "the Fire TV power button won't focus or turn off the projector";
          # Their own adb servers, so runs never touch one started by hand or each other.
          serverPort = 5038;
        };
        firetv = {
          address = config.projector.fireTvAddress;
          script = ./backkill.sh;
          description = "holding Back on the Fire TV remote won't quit apps";
          serverPort = 5039;
        };
      };
      watchdog = pkgs.writeShellApplication {
        name = "adb-script-watchdog";
        runtimeInputs = [
          pkgs.android-tools
          # The reachability probe's `timeout … bash -c`: a unit's PATH has no bash.
          pkgs.bash
          pkgs.coreutils
        ];
        text = ''
          # Usage: adb-script-watchdog ADDRESS SCRIPT
          target=$1:5555
          script=$2
          remote=/data/local/tmp/$(basename "$script" | cut -d- -f2-)
          trap 'adb kill-server >/dev/null 2>&1 || true' EXIT

          # Both power fully off or drop off the network asleep, so an unreachable one is fine.
          # shellcheck disable=SC2016
          if ! timeout 5 bash -c 'exec <"/dev/tcp/$1/5555"' _ "$1" 2>/dev/null; then
            echo "$target unreachable, off"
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
            echo "If unauthorized: approve this machine's key on the device (Always allow); on the projector, revoking authorizations also locks out its own Termux hook." >&2
            exit 1
          }
          on() { adb -s "$target" shell "$@" | tr -d '\r'; }
          # Exact match: `pgrep -f` also finds the `sh -c` adb runs it in.
          running() { adb -s "$target" shell "ps -A -o ARGS | grep -Fqx 'sh $remote'"; }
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
            on settings put global adb_allowed_connection_time 0 || true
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
          if [ "$(on sha256sum "$remote" 2>/dev/null | cut -d' ' -f1)" != "$(sha256sum < "$script" | cut -d' ' -f1)" ]; then
            echo "installing $remote"
            adb -s "$target" push "$script" "$remote" >/dev/null
            on chmod 600 "$remote"
            restart=1
          fi
          if [ -n "$restart" ] || ! running; then
            echo "starting $remote"
            # It kills the instance its pidfile names before taking over.
            on "setsid nohup sh $remote </dev/null >/dev/null 2>&1 &"
            sleep 3
            running || {
              echo "$remote did not stay up" >&2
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

      options.projector = {
        address = lib.mkOption {
          type = lib.types.str;
          example = "192.168.0.201";
          description = "The projector's LAN address (reserve it in the router's DHCP).";
        };
        fireTvAddress = lib.mkOption {
          type = lib.types.str;
          example = "192.168.0.135";
          description = "The Fire TV's LAN address (reserve it in the router's DHCP).";
        };
      };

      config = {
        systemd.services = lib.mapAttrs' (
          name: d:
          lib.nameValuePair "${name}-watchdog" {
            description = "Keep the ${name}'s Fire TV remote watcher running";
            after = [ "network-online.target" ];
            wants = [ "network-online.target" ];
            environment.ANDROID_ADB_SERVER_PORT = toString d.serverPort;
            serviceConfig = {
              Type = "oneshot";
              TimeoutStartSec = "2min";
              ExecStart = "${lib.getExe watchdog} ${d.address} ${d.script}";
              # The primary user's ADB key (~/.android/adbkey) is the one both
              # devices trust.
              User = config.system.primaryUser;
            };
          }
        ) devices;
        systemd.timers = lib.mapAttrs' (
          name: _:
          lib.nameValuePair "${name}-watchdog" {
            wantedBy = [ "timers.target" ];
            timerConfig = {
              OnBootSec = "2min";
              OnUnitActiveSec = "5min";
            };
          }
        ) devices;

        # A run that can't reach adbd (key revoked) or start the watcher leaves
        # the unit failed until the next one succeeds.
        monitoring.alerts = lib.mapAttrs' (
          name: d:
          lib.nameValuePair "${name}-watchdog" {
            title = "${name} remote watcher broken";
            expr = ''systemd_unit_state{name="${name}-watchdog.service",state="failed"} == 1'';
            for = "15m";
            description = "The Pi can't keep its script running on the ${name}, so ${d.description}. Check `journalctl -u ${name}-watchdog` on the Pi.";
          }
        ) devices;
      };
    };
}
