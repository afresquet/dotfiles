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
            requiredWorkflows."afresquet/dotfiles" = [
              "push:Check"
              "pull_request:Build"
            ];
          };

          monitoring = {
            hosts = [ "Dad-Server" ];
            extraScrapeConfigs = [
              {
                job_name = "samsung-tv";
                metrics_path = "/plugins/prometheus/api/metrics";
                static_configs = [ { targets = [ "192.168.0.186:8099" ]; } ];
              }
            ];
            extraDashboards.samsung-tv.json = ../../homelab/monitoring/dashboards/samsung-tv.json;
          };

          power = {
            restartAfterPowerFailure = true;
            restartAfterFreeze = true;
            sleep = {
              computer = "never";
              display = 30; # display can still sleep
              harddisk = "never";
            };
          };

          # Enable Automatic Login once in System Settings to create /etc/kcpassword.
          # nix-darwin can set the username but cannot create that file.
          system.defaults.loginwindow.autoLoginUser = config.system.primaryUser;

          # nix-darwin lacks these power settings. Power Nap can leave Tailscale unreachable.
          system.activationScripts.postActivation.text = ''
            pmset -a womp 1 powernap 0
            # Headless: nobody searches Spotlight here, so stop mds from indexing
            # every volume (and the Nix store) in the background.
            mdutil -a -i off >/dev/null
          '';

          determinateNix = {
            customSettings = {
              # Without the Pi cache this builder recompiles the kernel and firmware.
              extra-substituters = lib.mkBefore [ "https://nixos-raspberrypi.cachix.org" ];
              extra-trusted-public-keys = lib.mkBefore [
                "nixos-raspberrypi.cachix.org-1:4iMO9LXa8BqhU+Rpg6LQKiGa2lsNh/j2oiYLNOQ5sPI="
              ];
              # Everything built here is signed with this key, so the Pis accept
              # packages copied from this Mac (their `trusted-public-keys` has
              # `alvaros-mac-mini-1`) without trusting a user. The file is root's,
              # mode 600, and is not in this repo.
              secret-key-files = [ "/etc/nix/signing-key.sec" ];
              # This APFS volume is case-sensitive. Nix's default filename rewriting
              # breaks terminfo paths when the Linux builder reads the store directly.
              use-case-hack = false;
            };

            # The default VM runs out of memory compiling surrealdb-core.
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
