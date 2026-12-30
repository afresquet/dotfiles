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
      server
      mac-mini
    ];
  };

  flake.modules.nixos.mac-mini = { lib, config, ... }: {
    imports = with self.modules.nixos; [
      fhs-cache
      monitoring-server-telegram
      media-backend
      git-server
      bazarr-whisper
      home-assistant-voice
      jellyfin-aurora
      jellyfin-https
      navidrome
      aurral
      attic
      data-brokers
      github-agent
    ];

    nix.settings = {
      secret-key-files = [ "/etc/nix/signing-key.sec" ];
      # The Mini builds Home-Server closures, including the Pi kernel.
      extra-substituters = lib.mkAfter [ "https://nixos-raspberrypi.cachix.org" ];
      extra-trusted-public-keys = lib.mkAfter [
        "nixos-raspberrypi.cachix.org-1:4iMO9LXa8BqhU+Rpg6LQKiGa2lsNh/j2oiYLNOQ5sPI="
      ];
    };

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

    # Attic is tailnet-only, so the builder can pull without a token.
    attic.caches.fhs = {
      public = true;
      retention = "30 days";
      maxSize = 5 * 1024 * 1024 * 1024;
    };

    zramSwap = {
      enable = true;
      algorithm = "zstd";
      memoryPercent = 50;
    };
    swapDevices = [
      {
        device = "/var/lib/swapfile";
        size = 8192;
        priority = 0;
      }
    ];

    # This Toshiba USB bridge resets and drops reads under UAS.
    boot.kernelParams = [ "usb-storage.quirks=0480:0900:u" ];
    fileSystems."/mnt/hdd" = {
      device = "/dev/disk/by-uuid/672c0557-c9c4-4aa4-b6c0-4448f49e44f6";
      fsType = "ext4";
      options = [
        "noatime"
        "nofail"
      ];
    };
    services.smartd = {
      enable = true;
      autodetect = false;
      devices = [
        {
          device = "/dev/disk/by-id/ata-TOSHIBA_MQ04UBB400_Z1BAT1QNT";
          options = "-d sat -n standby,q";
        }
      ];
    };

    githubAgent = {
      appId = 5747695;
      concurrency = 4;
      requiredWorkflows."afresquet/dotfiles" = [
        "push:Check"
        "pull_request:Build"
      ];
    };
    systemd.services.github-agent.serviceConfig = {
      MemoryHigh = "5G";
      MemoryMax = "6G";
      MemorySwapMax = "4G";
    };
    agentTelegram.secretFile = ../../../secrets/agent-telegram-mac-mini.age;
    monitoring = {
      hosts = [
        "Dad-Server"
        "Alvaros-Mac-mini"
      ];
      serverHost = "127.0.0.1";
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

    # Keep file owners stable across reinstalls. The external disk outlives the OS.
    users.groups = {
      atticd.gid = 975;
      bazarr.gid = 712;
    };
    users.users = {
      atticd.uid = 984;
      aurral = lib.mkForce { uid = 710; };
      qbittorrent = lib.mkForce { uid = 711; };
      bazarr.uid = 712;
      navidrome = lib.mkForce { uid = 987; };
      slskd = lib.mkForce { uid = 401; };

      ${config.system.primaryUser} = {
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
