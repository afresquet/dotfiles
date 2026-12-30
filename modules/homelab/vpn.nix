{
  inputs,
  self,
  config,
  ...
}:
let
  inherit (config.meta) piAddress macMiniAddress;
in
{
  flake.modules.nixos.vpn =
    {
      lib,
      config,
      pkgs,
      ...
    }:
    let
      cfg = config.vpn;
      exporterPort = 9586;

      # Use a dashboard matching MindFlavor's metrics. Dashboards for mdlayher's exporter differ.
      wireguardDashboardJson = ./monitoring/dashboards/wireguard.json;
    in
    {
      imports = [
        inputs.agenix.nixosModules.default
        inputs.vpn-confinement.nixosModules.default
        self.modules.nixos.nixflix
        self.modules.nixos.monitoring-options
      ];

      options.vpn = {
        namespace = lib.mkOption {
          type = lib.types.str;
          default = config.nixflix.vpn.namespace;
          readOnly = true;
        };
        address = lib.mkOption {
          type = lib.types.str;
          default = config.vpnNamespaces.${cfg.namespace}.namespaceAddress;
          readOnly = true;
        };
      };

      config = {
        # nscd resolves in the host namespace, bypassing the VPN's DNS settings.
        services.nscd.enable = false;
        system.nssModules = lib.mkForce [ ];
        # avahi.nix enables nssmdns, which would otherwise leave mdns*_minimal
        # in nsswitch.conf pointing at libraries stripped by nssModules = [].
        services.avahi = {
          nssmdns4 = lib.mkForce false;
          nssmdns6 = lib.mkForce false;
        };
        # VPN units mask /run/nscd. Their mount namespaces need the path even with nscd disabled.
        systemd.tmpfiles.rules = [ "d /run/nscd 0755 root root -" ];

        age.secrets.mullvad-wg = {
          file = ../../secrets/mullvad-wg.age;
        };

        nixflix.vpn = {
          enable = true;
          wgConfFile = config.age.secrets.mullvad-wg.path;
          # Only the host: Caddy and the exporters reach the confined
          # services through the bridge, nothing on the LAN does.
          allowedIngress = [ "127.0.0.1/32" ];
        };

        vpnNamespaces.${cfg.namespace} = {
          portMappings = [
            {
              from = exporterPort;
              to = exporterPort;
              protocol = "tcp";
            }
          ];
        };

        services.prometheus.exporters.wireguard = {
          enable = true;
          listenAddress = "0.0.0.0";
          port = exporterPort;
          withRemoteIp = true;
          latestHandshakeDelay = true;
        };

        # Only the VPN namespace can see wg0.
        systemd.services.prometheus-wireguard-exporter.vpnConfinement = {
          enable = true;
          vpnNamespace = cfg.namespace;
        };

        # Only the Mini can reach the namespace bridge. Allow the Pi to scrape this exporter.
        monitoring.exporters.wireguard.port = 19586;
        systemd.services.wireguard-metrics-forward = {
          wantedBy = [ "multi-user.target" ];
          after = [ "tailscaled.service" ];
          serviceConfig = {
            ExecStart = "${lib.getExe pkgs.socat} TCP4-LISTEN:${toString config.monitoring.exporters.wireguard.port},bind=${macMiniAddress},range=${piAddress}/32,reuseaddr,fork TCP4:${cfg.address}:${toString exporterPort}";
            DynamicUser = true;
            Restart = "on-failure";
            RestartSec = "15s";
          };
        };

        monitoring.dashboards.wireguard.json = wireguardDashboardJson;

        monitoring.alerts = {
          # WireGuard re-handshakes every 2 minutes while traffic flows; peers
          # stop accepting packets 3 minutes after the last one.
          vpn-handshake = {
            title = "VPN tunnel down";
            expr = "wireguard_latest_handshake_delay_seconds > 300";
            description = "No WireGuard handshake with Mullvad for over 5 minutes: qBittorrent and slskd are offline. Check `journalctl -u wg` on the Mini.";
          };
          vpn-metrics = {
            title = "VPN handshake metric missing";
            expr = ''absent(wireguard_latest_handshake_delay_seconds{job="wireguard"}) and on() (up{job="wireguard"} == 1)'';
            description = "The exporter is up but reports no handshake delay. Check its peers and metric names.";
          };
          vpn-namespace = {
            title = "VPN namespace down";
            expr = ''up{job="wireguard"} == 0 or absent(up{job="wireguard"})'';
            description = "The wireguard exporter is unreachable: wg.service is probably stopped, which stops every confined service with it (or the whole Mini is down). Check `systemctl status wg` on the Mini.";
          };
        };
      };
    };
}
