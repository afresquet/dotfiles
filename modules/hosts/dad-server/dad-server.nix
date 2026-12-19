{
  inputs,
  self,
  config,
  ...
}:
let
  inherit (config.meta) keys tailnet macMiniAddress;
  disk = "/dev/disk/by-id/ata-KINGSTON_SA400S37120G_50026B76827886F1";
in
{
  perSystem =
    { lib, pkgs, ... }:
    let
      inherit (self.nixosConfigurations.Dad-Server.config) networking system;
    in
    {
      apps.deploy-dad = {
        type = "app";
        program = lib.getExe (
          pkgs.writeShellApplication {
            name = "deploy-dad";
            runtimeInputs = [
              pkgs.git
              pkgs.nh
            ];
            text = ''
              exec nh os switch "$(git rev-parse --show-toplevel)" \
                -H ${networking.hostName} \
                --target-host ${system.primaryUser}@${lib.toLower networking.hostName} \
                -e passwordless "$@"
            '';
          }
        );
        meta.description = "Deploy Dad-Server from this checkout";
      };
    };

  flake.nixosConfigurations.Dad-Server = inputs.nixpkgs.lib.nixosSystem {
    modules = [
      (
        { config, ... }:
        {
          imports = with self.modules.nixos; [
            base
            bootloader
            home-assistant
            monitoring-agent
            inputs.disko.nixosModules.disko
            ./hardware-configuration.nix
          ];

          networking.hostName = "Dad-Server";

          # Dad-Server can't reach the tailnet resolver, so Loki needs a static host entry.
          networking.hosts.${macMiniAddress} = [ "alvaros-mac-mini.${tailnet}" ];
          monitoring = {
            serverHost = "alvaros-mac-mini.${tailnet}";
            alerts.dad-home-assistant = {
              title = "Dad's Home Assistant is down";
              expr = ''systemd_unit_state{instance="${config.monitoring.targetHost}:${toString config.monitoring.exporters.systemd.port}", name="podman-home-assistant.service", state="active"} == 0'';
              description = "The Home Assistant container isn't running on Dad-Server. Check `journalctl -u podman-home-assistant` there.";
            };
          };

          # The Pi's Caddy (home-assistant-dad.<domain>), over the tailnet.
          home-assistant-container.trustedProxies = [
            "100.64.0.0/10"
            "fd7a:115c:a1e0::/48"
          ];

          # Joins with a key created with tag:dad; the flag must match the
          # key's tags, or `tailscale up` refuses it.
          tailscale.authKey = ../../../secrets/tailscale-auth-dad.age;
          # The tailnet policy blocks access to Pi-hole. Keep the LAN resolver.
          services.tailscale = {
            useRoutingFeatures = "server";
            extraUpFlags = [
              "--advertise-tags=tag:dad"
              "--accept-dns=false"
              "--advertise-exit-node"
            ];
            extraSetFlags = [
              "--accept-dns=false"
              "--advertise-exit-node"
            ];
          };
          # The router's resolver breaks larger answers (cache.nixos.org's
          # CNAME chain) when queries carry EDNS0, so glibc gets nothing back.
          networking.resolvconf.dnsExtensionMechanism = false;

          # Redirect locally so Home Assistant sees the original client address.
          services.avahi.settings.server = {
            host-name = "home-assistant";
            allow-interfaces = [ "enp3s0" ];
          };
          # Forwarded HTTP from exit-node clients must keep its destination.
          networking.firewall = {
            extraCommands = ''
              for ipt in iptables ip6tables; do
                # A firewall reload can leave the old, unrestricted redirect behind.
                $ipt -t nat -D PREROUTING -p tcp --dport 80 -j REDIRECT --to-ports 8123 2>/dev/null || true
                $ipt -t nat -D PREROUTING -i enp3s0 -m addrtype --dst-type LOCAL -p tcp --dport 80 -j REDIRECT --to-ports 8123 2>/dev/null || true
                $ipt -t nat -A PREROUTING -i enp3s0 -m addrtype --dst-type LOCAL -p tcp --dport 80 -j REDIRECT --to-ports 8123
              done
            '';
            extraStopCommands = ''
              for ipt in iptables ip6tables; do
                $ipt -t nat -D PREROUTING -i enp3s0 -m addrtype --dst-type LOCAL -p tcp --dport 80 -j REDIRECT --to-ports 8123 2>/dev/null || true
              done
            '';
          };

          disko.devices.disk.main = {
            type = "disk";
            device = disk;
            content = {
              type = "gpt";
              partitions = {
                ESP = {
                  size = "1G";
                  type = "EF00";
                  content = {
                    type = "filesystem";
                    format = "vfat";
                    mountpoint = "/boot";
                    mountOptions = [ "umask=0077" ];
                  };
                };
                root = {
                  size = "100%";
                  content = {
                    type = "filesystem";
                    format = "ext4";
                    mountpoint = "/";
                  };
                };
              };
            };
          };

          zramSwap.enable = true;

          # This headless account has no password. Remote administration uses SSH keys.
          users.users.${config.system.primaryUser} = {
            isNormalUser = true;
            extraGroups = [
              "networkmanager"
              "wheel"
            ];
            openssh.authorizedKeys.keys = with keys; [
              afresquet
              alvaroDesktop
              alvaroLaptop
              alvarosMacMini
              alvaroPhone
              rexPhone
            ];
          };
          security.sudo.wheelNeedsPassword = false;
          # So `nh os switch --target-host` can copy paths built elsewhere;
          # wheel is root already through the sudo above.
          nix.settings.trusted-users = [ "@wheel" ];

          autoUpgrade = {
            allowReboot = true;
            dates = "02..05:00";
          };
          system.autoUpgrade.rebootWindow = {
            lower = "02:00";
            upper = "06:00";
          };

          system.stateVersion = "27.05";
        }
      )
    ];
  };
}
