{
  inputs,
  self,
  config,
  ...
}:
let
  inherit (config.meta) keys user;
  inherit (inputs) aurora;
  system = "aarch64-linux";
in
{
  flake.nixosConfigurations.Alvaros-Mac-mini = aurora.inputs.nixpkgs.lib.nixosSystem {
    inherit system;
    modules = with self.modules.nixos; [
      apple-silicon
      core
      overnight-upgrades
      mac-mini
    ];
  };

  flake.modules.nixos.mac-mini = { lib, config, ... }: {
    imports = with self.modules.nixos; [
      tailscale-client
      cachix
      fhs-cache
      monitoring-server-telegram
      data-brokers
      github-agent
    ];

    # iets fetches missing inputs directly, outside the agent's HTTP proxy.
    # Match boot-m1n1's priority so both lists survive the merge.
    system.extraDependencies = lib.mkForce (
      let
        sources =
          inputs:
          map (input: {
            key = input.outPath;
            inherit input;
          }) (builtins.attrValues inputs);
      in
      map (node: node.key) (
        builtins.genericClosure {
          startSet = sources (removeAttrs inputs [ "self" ]);
          operator = node: sources (node.input.inputs or { });
        }
      )
    );

    githubAgent = {
      appId = 5747695;
      concurrency = 4;
      requiredWorkflows."afresquet/dotfiles" = [
        "push:Check"
        "pull_request:Build"
      ];
    };
    agentTelegram.secretFile = ../../../secrets/agent-telegram-mac-mini.age;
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
    services.grafana.settings.unified_alerting.enabled = true;

    aurora = {
      desktop = "minimal";
      openssh.startAtBoot = true;
      firstboot.passwordHooks = false;
      imageLayout = lib.mkForce {
        rootUUID = "3e38403c-c023-5cd8-ad8a-2b5201ea9a1e";
        bootUUID = "8fa8c04c-7c24-55db-bbf5-5b077e43a6a5";
        efiUUID = "1F0F-7CA6";
      };
    };
    system.stateVersion = "26.05";

    networking.hostName = "Alvaros-Mac-mini";

    users.users.${config.system.primaryUser} = {
      isNormalUser = true;
      uid = 1000;
      inherit (user) description;
      extraGroups = [ "wheel" ];
      openssh.authorizedKeys.keys = with keys; [
        afresquet
        alvaroDesktop
        alvaroLaptop
        homeServer
        alvaroPhone
        rexPhone
      ];
    };
  };

  flake.homeConfigurations."afresquet@Alvaros-Mac-mini" =
    inputs.home-manager.lib.homeManagerConfiguration
      {
        pkgs = import inputs.nixpkgs {
          inherit system;
          overlays = [
            self.overlays.additions
            self.overlays.modifications
          ];
        };
        modules = [
          {
            imports = with self.modules.homeManager; [
              base
              tailscale
              auto-upgrade
              agent-telegram
              obsidian-livesync
            ];
            autoUpgrade.configuration = "afresquet@Alvaros-Mac-mini";
            agentTelegram.hostName = "Alvaros-Mac-mini";
            programs.helix.settings.editor.clipboard-provider = "termcode";
          }
        ];
      };
}
