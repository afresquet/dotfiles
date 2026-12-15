{
  inputs,
  self,
  config,
  ...
}:
let
  inherit (config.meta) keys tailnet;
  disk = "/dev/disk/by-id/ata-KINGSTON_SA400S37120G_50026B76827886F1";
in
{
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

          # The tailnet policy has to let tag:dad reach the Mac mini's Loki.
          # Without tailnet DNS (below) its name comes from /etc/hosts:
          # Tailscale keeps a node's address for good.
          networking.hosts."100.72.235.40" = [ "alvaros-mac-mini.${tailnet}" ];
          monitoring = {
            serverHost = "alvaros-mac-mini.${tailnet}";
            alerts.dad-home-assistant = {
              title = "Dad's Home Assistant is down";
              expr = ''systemd_unit_state{instance=~"dad-server\\..*", name="podman-home-assistant.service", state="active"} == 0'';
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
          # The tailnet's DNS is the Pi's Pi-hole, which the policy keeps
          # tag:dad from reaching (and which shouldn't be its single point of
          # failure anyway): resolve through the LAN's router instead.
          services.tailscale = {
            extraUpFlags = [
              "--advertise-tags=tag:dad"
              "--accept-dns=false"
            ];
            extraSetFlags = [ "--accept-dns=false" ];
          };
          # The router's resolver breaks larger answers (cache.nixos.org's
          # CNAME chain) when queries carry EDNS0, so glibc gets nothing back.
          networking.resolvconf.dnsExtensionMechanism = false;

          # http://home-assistant.local on the LAN, with no port: Avahi's name
          # rather than the hostname, which the tailnet name comes from. A
          # kernel redirect rather than a proxy, so HA sees the client's own
          # address.
          services.avahi.settings.server = {
            host-name = "home-assistant";
            allow-interfaces = [ "enp3s0" ];
          };
          networking.firewall = {
            extraCommands = ''
              for ipt in iptables ip6tables; do
                $ipt -t nat -D PREROUTING -p tcp --dport 80 -j REDIRECT --to-ports 8123 2>/dev/null || true
                $ipt -t nat -A PREROUTING -p tcp --dport 80 -j REDIRECT --to-ports 8123
              done
            '';
            extraStopCommands = ''
              for ipt in iptables ip6tables; do
                $ipt -t nat -D PREROUTING -p tcp --dport 80 -j REDIRECT --to-ports 8123 2>/dev/null || true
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

          # Keys only, no password at all: nobody logs in at the console, and
          # sudo over SSH is already gated by the key.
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

          # Headless and far away: upgrade (and reboot for a new kernel) only
          # overnight, like the Pi.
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
