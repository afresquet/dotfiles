{
  inputs,
  self,
  config,
  ...
}:
let
  inherit (config.meta) keys tailnet;
in
{
  flake.nixosConfigurations.Home-Server = inputs.nixos-raspberrypi.lib.nixosSystem {
    system = "aarch64-linux";
    modules = [
      (
        {
          config,
          lib,
          pkgs,
          ...
        }:
        {
          imports = with self.modules.nixos; [
            inputs.nixos-raspberrypi.nixosModules.raspberry-pi-5.base
            inputs.nixos-raspberrypi.nixosModules.sd-image
            base
            server
            pihole
            caddy
            dashboard
            dad-web-dns
            media-proxy
            home-assistant-proxy
            furbo
            zigbee
            music-assistant
            obsidian-livesync
            projector
            monitoring-server-telegram
          ];

          networking.hostName = "Home-Server";
          system.primaryUser = "pi";

          # Accept builds signed by the Mini without granting the SSH user Nix daemon trust.
          nix.settings.extra-trusted-public-keys = [
            "alvaros-mac-mini-1:giqVho0+L/l5+xMGZSyys7ntJxXAD+ga/zH/kELChBY="
          ];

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
            dashboards.samsung-tv.json = ../../homelab/monitoring/dashboards/samsung-tv.json;
          };
          services.grafana.settings.unified_alerting.enabled = true;

          agentTelegram.secretFile = ../../../secrets/agent-telegram-home-server.age;

          home-assistant-container.packages = {
            christmas_tree = ./home-assistant/christmas-tree.yaml;
            dune_weaver = ./home-assistant/dune-weaver.yaml;
            electricity = ./home-assistant/electricity.yaml;
            homekit = ./home-assistant/homekit.yaml;
            indoor_camera = ./home-assistant/indoor-camera.yaml;
            laundry_done = ./home-assistant/laundry-done.yaml;
            nyx_food = ./home-assistant/nyx-food.yaml;
            presence = ./home-assistant/presence.yaml;
            samsung_tv = ./home-assistant/samsung-tv.yaml;
            wake_desktop = ./home-assistant/wake-desktop.yaml;
          };
          reverseProxy.services = {
            dune-weaver.upstream = "192.168.0.37:80";
            home-assistant-dad.upstream = "dad-server.${tailnet}:8123";
          };
          projector = {
            address = "192.168.0.201";
            fireTvAddress = "192.168.0.135";
          };
          zigbee.device = "/dev/serial/by-id/usb-ITead_Sonoff_Zigbee_3.0_USB_Dongle_Plus_121080dc0ca1ef11824eaaa361ce3355-if00-port0";
          # extraUpFlags only runs during enrollment. Reconcile routes on existing nodes too.
          services.tailscale = {
            useRoutingFeatures = "server";
            extraSetFlags = [
              "--advertise-routes=192.168.0.37/32"
            ];
          };

          nixpkgs.overlays = [
            # The newer Pi-hole exporter recovers from scrape timeouts.
            (
              final: _:
              let
                cachedPkgs = inputs.nixpkgs.legacyPackages.${final.stdenv.hostPlatform.system};
              in
              {
                inherit (cachedPkgs)
                  grafana
                  grafana-alloy
                  grafana-loki
                  grafanaPlugins
                  prometheus-pihole-exporter
                  ;
              }
            )
          ];

          # Sonos speakers send event callbacks to Home Assistant on the wired LAN.
          networking.firewall.interfaces.end0.allowedTCPPorts = [ 1400 ];

          # Let Pi-hole handle MagicDNS forwarding without NetworkManager replacing the resolver.
          networking.networkmanager.dns = "none";
          networking.nameservers = [ "127.0.0.1" ];

          age.secrets.desktop-mac.file = ../../../secrets/desktop-mac.age;
          virtualisation.oci-containers.containers.home-assistant.volumes = [
            "${config.age.secrets.desktop-mac.path}:/run/desktop-mac:ro"
            "/run/home-assistant/indoor-camera.json:/config/indoor-camera.json:ro"
            "/run/home-assistant/homekit-filter.json:/config/homekit-filter.json:ro"
            "${./home-assistant/energy-costs.yaml}:/config/energy-costs.yaml:ro"
            "${./home-assistant/energy.jinja}:/config/custom_templates/energy.jinja:ro"
          ];
          systemd.services.podman-home-assistant = {
            restartTriggers = [ config.age.secrets.desktop-mac.file ];
            preStart = ''
              ${
                lib.getExe (pkgs.python3.withPackages (ps: [ ps.pyyaml ]))
              } ${./home-assistant/prepare.py} /var/lib/home-assistant \
                ${./home-assistant/homekit-entities.json} ${./home-assistant/dashboard.yaml} \
                /run/home-assistant/indoor-camera.json > /run/home-assistant/homekit-filter.json
            '';
          };

          # The Pi kernel disables memory cgroups by default. Without them the
          # exporters report zero memory usage for every unit and container.
          boot.kernelParams = [
            "cgroup_enable=memory"
            "cgroup_memory=1"
            # Disabling NVMe and PCIe power saving stopped hard freezes on this Pi 5.
            # See home-assistant/operating-system#5098.
            "nvme_core.default_ps_max_latency_us=0"
            "pcie_aspm=off"
          ];

          boot.kernel.sysctl = {
            "kernel.softlockup_panic" = 1;
            "kernel.hung_task_panic" = 1;
            "kernel.panic" = 10;
          };
          boot.zfs.forceImportRoot = false;

          zramSwap = {
            enable = true;
            algorithm = "zstd";
            memoryPercent = 50;
          };

          swapDevices = [
            {
              device = "/var/lib/swapfile";
              size = 4096; # MiB
            }
          ];

          services.smartd = {
            enable = true;
            autodetect = false;
            devices = [
              { device = "/dev/disk/by-id/nvme-CT500P310SSD8_25475480C930"; }
            ];
          };

          # The hardware watchdog can recover a hung kernel when software watchdogs cannot.
          systemd.settings.Manager.RuntimeWatchdogSec = "15s";

          users.users.${config.system.primaryUser} = {
            isNormalUser = true;
            initialPassword = "pi";
            extraGroups = [
              "wheel"
              "networkmanager"
            ];
            description = "Pi";
            # The nushell the home config (unstable) is written for, not the
            # system's stable one, which can lag behind its config syntax.
            shell = lib.mkForce self.homeConfigurations."pi@Home-Server".config.programs.nushell.package;
            openssh.authorizedKeys.keys = with keys; [
              afresquet
              alvaroDesktop
              alvaroLaptop
              alvarosMacMini
              alvaroPhone
              rexPhone
            ];
          };

          system.stateVersion = "25.05";
        }
      )
    ];
  };

  flake.homeConfigurations."pi@Home-Server" = inputs.home-manager.lib.homeManagerConfiguration {
    pkgs = import inputs.nixpkgs {
      system = "aarch64-linux";
      overlays = [
        self.overlays.additions
        self.overlays.modifications
      ];
    };
    modules = [
      {
        imports = with self.modules.homeManager; [
          base
          auto-upgrade
          agent-telegram
          tailscale
        ];

        home.username = self.nixosConfigurations.Home-Server.config.system.primaryUser;
        nixosAllowedUnfree = self.nixosConfigurations.Home-Server.config.allowedUnfree;
        autoUpgrade.configuration = "pi@Home-Server";
        agentTelegram.hostName = "Home-Server";

        home.stateVersion = "25.05";

        programs.helix.settings.editor.clipboard-provider = "termcode";

        # nh 4.5 activates through `systemd-run --output=cat`, which the
        # stable systemd this system runs doesn't know; use the system's nh.
        programs.nh.package = self.nixosConfigurations.Home-Server.config.programs.nh.package;
      }
    ];
  };
}
