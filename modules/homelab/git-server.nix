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
      # SSH, opened on the tailnet interface only.
      port = 23231;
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

      services.soft-serve = {
        enable = true;
        settings = {
          name = "Home-Server";
          initial_admin_keys = adminKeys;
          ssh = {
            listen_addr = ":${toString port}";
            public_url = "ssh://home-server:${toString port}";
          };
          # SSH only: the git daemon and HTTP transports would be extra ways in.
          git.enabled = false;
          http.enabled = false;
        };
      };

      # Soft Serve seeds these as anon read-only and keyless allowed, and only
      # exposes them as runtime settings stored in its DB. Pin them on every
      # start (it reads them per request, so no restart is needed).
      # The nixpkgs unit sets ExecPaths=/var/lib/soft-serve/repos without
      # creating it, so the sandbox fails to set up (226/NAMESPACE) on a fresh
      # install. nixpkgs unstable adds it to StateDirectory like this; the
      # assertion says when the Pi's stable release may have caught up.
      systemd.services.soft-serve.serviceConfig.StateDirectory =
        lib.mkForce "soft-serve soft-serve/repos";

      assertions = [
        {
          assertion = !lib.versionAtLeast config.system.nixos.release "26.11";
          message = "git-server: on nixpkgs ${config.system.nixos.release}; check whether nixos/modules/services/misc/soft-serve.nix now has soft-serve/repos in StateDirectory, and if so drop the mkForce in modules/homelab/git-server.nix (otherwise bump this version)";
        }
      ];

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

      # Daily snapshots on the HDD. Each one is a full tree, but unchanged files
      # are hardlinks to the previous snapshot, so they cost almost nothing.
      # Snapshots (not a mirror) so a deleted or force-pushed repo is recoverable.
      systemd.services.git-server-backup =
        let
          backupScript = pkgs.writeShellApplication {
            name = "git-server-backup";
            runtimeInputs = [
              pkgs.coreutils
              pkgs.rsync
              pkgs.sqlite
            ];
            text = ''
              # DynamicUser keeps the real data under /var/lib/private.
              src=/var/lib/private/soft-serve
              dest=${lib.escapeShellArg backup.dir}
              today=$(date +%F)
              partial="$dest/$today.partial"
              mkdir -p "$dest"

              tmp=$(mktemp -d)
              trap 'rm -rf "$tmp" "$partial"' EXIT
              # Consistent copy of the live DB rather than whatever rsync catches.
              sqlite3 -cmd ".timeout 30000" "$src/soft-serve.db" ".backup '$tmp/soft-serve.db'"

              link=()
              if [ -d "$dest/latest" ]; then
                link=(--link-dest="$dest/latest")
              fi
              rsync -a --delete "''${link[@]}" \
                --exclude='soft-serve.db*' \
                "$src/" "$partial/"
              cp "$tmp/soft-serve.db" "$partial/"
              rm -rf "''${dest:?}/$today"
              mv "$partial" "$dest/$today"
              ln -sfn "$today" "$dest/latest"

              # By name: rsync -a copies the source's mtimes onto the snapshot dirs.
              cutoff=$(date -d "-${toString backup.keepDays} days" +%F)
              for snap in "$dest"/????-??-??; do
                if [ -d "$snap" ] && [[ "$(basename "$snap")" < "$cutoff" ]]; then
                  rm -rf "$snap"
                fi
              done
            '';
          };
        in
        {
          description = "Snapshot the git server to the HDD";
          unitConfig.RequiresMountsFor = [ backup.dir ];
          serviceConfig = {
            Type = "oneshot";
            ExecStart = lib.getExe backupScript;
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
}
