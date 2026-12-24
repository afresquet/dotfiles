{ self, ... }:
{
  flake.modules.nixos.git-server =
    {
      lib,
      config,
      pkgs,
      ...
    }:
    let
      inherit (config.gitServer) port;
      # Admin access. Checked live against the config on every connection, so
      # removing a key from the user revokes it. Every other key is anonymous,
      # and anonymous access is pinned to no-access.
      adminKeys = config.users.users.${config.system.primaryUser}.openssh.authorizedKeys.keys;
      backup = {
        dir = "/mnt/hdd/backups/git-server";
        keepDays = 30;
      };
      stateDir = "/var/lib/soft-serve";
      sqlite = lib.getExe pkgs.sqlite;
    in
    {
      imports = [ self.modules.nixos.primary-user ];

      options.gitServer.port = lib.mkOption {
        type = lib.types.port;
        readOnly = true;
        default = 23231;
      };
      config = {
        services.soft-serve = {
          enable = true;
          settings = {
            name = "Home-Server";
            initial_admin_keys = adminKeys;
            ssh = {
              listen_addr = ":${toString port}";
              public_url = "ssh://home-server:${toString port}";
            };
            git.enabled = false;
            http.enabled = false;
          };
        };

        # Soft Serve seeds these as anon read-only and keyless allowed, and only
        # exposes them as runtime settings stored in its DB. Pin them on every
        # start (it reads them per request, so no restart is needed).
        systemd.services.soft-serve.serviceConfig.ExecStartPost = lib.getExe (
          pkgs.writeShellApplication {
            name = "soft-serve-lock-down";
            runtimeInputs = [
              pkgs.coreutils
              pkgs.gnugrep
            ];
            text = ''
              db=${stateDir}/soft-serve.db
              for _ in $(seq 50); do
                if ${sqlite} "$db" "SELECT 1 FROM settings WHERE key = 'anon_access'" 2>/dev/null | grep -q 1; then
                  exec ${sqlite} -cmd ".timeout 5000" "$db" "
                    UPDATE settings SET value = 'no-access', updated_at = CURRENT_TIMESTAMP WHERE key = 'anon_access';
                    UPDATE settings SET value = 'false', updated_at = CURRENT_TIMESTAMP WHERE key = 'allow_keyless';
                  "
                fi
                sleep 0.2
              done
              echo "soft-serve settings table never appeared" >&2
              exit 1
            '';
          }
        );

        networking.firewall.interfaces.tailscale0.allowedTCPPorts = [ port ];

        # Hard links keep daily snapshots cheap while preserving deleted or force-pushed repositories.
        systemd.services.git-server-backup =
          let
            backupScript = pkgs.writeShellApplication {
              name = "git-server-backup";
              runtimeInputs = [
                pkgs.coreutils
                pkgs.rsync
                pkgs.git
                pkgs.systemd
                pkgs.findutils
                pkgs.sqlite
              ];
              text = ''
                # DynamicUser keeps the real data under /var/lib/private.
                src=/var/lib/private/soft-serve
                dest=${lib.escapeShellArg backup.dir}
                keepDays=${toString backup.keepDays}
                marker=/run/git-server-backup/restart
              ''
              + builtins.readFile ./git-server-backup.sh;
            };
          in
          {
            description = "Snapshot the git server to the HDD";
            unitConfig.RequiresMountsFor = [ backup.dir ];
            serviceConfig = {
              Type = "oneshot";
              RuntimeDirectory = "git-server-backup";
              ExecStart = lib.getExe backupScript;
              # Also restore service after a timeout or a killed backup process.
              ExecStopPost = "${lib.getExe' pkgs.bash "bash"} -c 'if test -f /run/git-server-backup/restart; then ${lib.getExe' pkgs.systemd "systemctl"} --no-block start soft-serve.service; fi'";
            };
          };

        systemd.timers.git-server-backup = {
          wantedBy = [ "timers.target" ];
          timerConfig = {
            OnCalendar = "04:00";
            Persistent = true;
            RandomizedDelaySec = "15m";
          };
        };
      };
    };
}
