# Alvaros-Mac-mini: the headless nix-darwin server (Prometheus, Grafana, Loki)
# and its home config.
{
  inputs,
  self,
  config,
  ...
}:
let
  inherit (config.meta) keys;
in
{
  flake.darwinConfigurations.Alvaros-Mac-mini = inputs.nix-darwin.lib.darwinSystem {
    modules = [
      (
        { lib, config, ... }:
        {
          imports = with self.modules.darwin; [
            base
            altserver
            brave
            rpi-imager
            ssh
            screensharing
            tailscale
            monitoring
            monitoring-telegram
            auto-upgrade
            agent-telegram
            github-agent
            fhs-cache
            data-brokers
          ];

          networking.hostName = "Alvaros-Mac-mini";
          users.users.${config.system.primaryUser}.openssh.authorizedKeys.keys = with keys; [
            afresquet
            alvaroDesktop
            alvaroLaptop
            homeServer
            alvaroPhone
            rexPhone
          ];

          agentTelegram.secretFile = ../../../secrets/agent-telegram-mac-mini.age;
          githubAgent = {
            appId = 5747695;
            concurrency = 4;
          };

          monitoring = {
            hosts = [ "Dad-Server" ];
            # Living room Samsung TV (Vetro Prometheus exporter Shard on the LAN).
            extraScrapeConfigs = [
              {
                job_name = "samsung-tv";
                metrics_path = "/plugins/prometheus/api/metrics";
                static_configs = [ { targets = [ "192.168.0.186:8099" ]; } ];
              }
            ];
            extraDashboards.samsung-tv.json = ../../homelab/monitoring/dashboards/samsung-tv.json;
          };

          # Server-mode: this Mini is headless, runs Prometheus/Grafana 24/7, and
          # should come back from anything (sleep, freeze, power loss) without the
          # user touching it.
          power = {
            restartAfterPowerFailure = true;
            restartAfterFreeze = true;
            sleep = {
              computer = "never";
              display = 30; # display can still sleep
              harddisk = "never";
            };
          };

          # Auto-login. nix-darwin sets the loginwindow preference; macOS also reads
          # /etc/kcpassword which holds an obfuscated copy of the password. The
          # kcpassword file gets created the first time you toggle "Automatic login"
          # in System Settings → Users & Groups (it needs to know the password). After
          # that the nix-darwin setting keeps the username pinned across rebuilds.
          system.defaults.loginwindow.autoLoginUser = config.system.primaryUser;

          # nix-darwin's power module covers sleep + auto-restart but not these two.
          # `pmset -a` writes to NVRAM so it sticks across reboots.
          #   womp 1     wake on magic packet (so anything on the LAN can WoL it)
          #   powernap 0 disable powernap to avoid weird half-awake states that
          #              break Tailscale connectivity
          system.activationScripts.postActivation.text = ''
            pmset -a womp 1 powernap 0
            # Headless: nobody searches Spotlight here, so stop mds from indexing
            # every volume (and the Nix store) in the background.
            mdutil -a -i off >/dev/null
          '';

          determinateNix = {
            customSettings = {
              # The Pi kernel and firmware are compiled from source without this
              # cache (see darwin.base for why it is set for everyone). Ahead of
              # devenv's, as before.
              extra-substituters = lib.mkBefore [ "https://nixos-raspberrypi.cachix.org" ];
              extra-trusted-public-keys = lib.mkBefore [
                "nixos-raspberrypi.cachix.org-1:4iMO9LXa8BqhU+Rpg6LQKiGa2lsNh/j2oiYLNOQ5sPI="
              ];
              # Everything built here is signed with this key, so the Pis accept
              # packages copied from this Mac (their `trusted-public-keys` has
              # `alvaros-mac-mini-1`) without trusting a user. The file is root's,
              # mode 600, and is not in this repo.
              secret-key-files = [ "/etc/nix/signing-key.sec" ];
              # /nix is a case-sensitive APFS volume (installed with
              # `--case-sensitive`). Nix doesn't detect that and renames colliding
              # names (terminfo/l -> l~nix~case~hack~1) by default on macOS, and the
              # native Linux builder reads the store directly and sees the renamed
              # files, so NixOS initrds built here lose terminfo/l/linux.
              use-case-hack = false;
            };

            # The Linux builder VM (Pi images) defaults to 8 GiB / 1 CPU, which gets
            # the Rust compiler OOM-killed on surrealdb-core. 12 GiB of the Mac's 16.
            determinateNixd.builder = {
              memoryBytes = 12 * 1024 * 1024 * 1024;
              cpuCount = 4;
            };
          };
        }
      )
    ];
  };

  flake.homeConfigurations."afresquet@Alvaros-Mac-mini" =
    inputs.home-manager.lib.homeManagerConfiguration
      {
        pkgs = import inputs.nixpkgs {
          system = "aarch64-darwin";
          overlays = [
            self.overlays.additions
            self.overlays.modifications
          ];
        };
        modules = [
          {
            imports = with self.modules.homeManager; [
              desktop
              auto-upgrade
              agent-telegram
              obsidian-livesync
              data-brokers
            ];

            autoUpgrade.configuration = "afresquet@Alvaros-Mac-mini";
            agentTelegram.hostName = "Alvaros-Mac-mini";

            stylix.opacity.terminal = 0.95;

            programs.helix.settings.editor.clipboard-provider = "termcode";
          }
        ];
      };
}
