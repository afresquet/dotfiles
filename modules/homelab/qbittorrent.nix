{
  inputs,
  self,
  config,
  ...
}:
let
  inherit (config.meta) domain;
in
{
  flake.modules.nixos.qbittorrent =
    {
      lib,
      config,
      pkgs,
      ...
    }:
    let
      inherit (config.vpn) namespace;

      inherit (config.services.qbittorrent) profileDir webuiPort;
      torrentingPort = 6881;
      exporterPort = 17871;

      configFile = "${profileDir}/qBittorrent/config/qBittorrent.conf";

      applyPasswordScript = pkgs.writeShellApplication {
        name = "qbittorrent-apply-password";
        text = ''
          HASH=$(< "${config.age.secrets.qbittorrent-webuipw.path}")
          HASH=''${HASH//$'\r'/}
          HASH=''${HASH//$'\n'/}
          if [ -z "$HASH" ]; then
            echo "qbittorrent-webuipw secret is empty" >&2
            exit 1
          fi
          escaped=''${HASH//\\/\\\\}
          escaped=''${escaped//&/\\&}
          escaped=''${escaped//|/\\|}
          ${lib.getExe pkgs.gnused} -i "s|PBKDF2_PLACEHOLDER|$escaped|" "${configFile}"
        '';
      };

      # Mullvad can change the tunnel address on key rotation. Read it from wg0
      # inside the namespace when the service starts.
      applyInterfaceAddressScript = pkgs.writeShellApplication {
        name = "qbittorrent-apply-interface-address";
        text = ''
          IP=$(${lib.getExe' pkgs.iproute2 "ip"} -j -4 addr show wg0 | ${lib.getExe pkgs.jq} -er '.[0].addr_info[0].local // empty')
          ${lib.getExe pkgs.gnused} -i "s|WG_INTERFACE_ADDRESS_PLACEHOLDER|$IP|" "${configFile}"
        '';
      };

      # Other confined clients share the subnet. Trust only the host end of the bridge.
      bridgeHost = "${config.vpnNamespaces.${namespace}.bridgeAddress}/32";
    in
    {
      imports = [
        inputs.agenix.nixosModules.default
        self.modules.nixos.nixflix
        self.modules.nixos.vpn
        self.modules.nixos.proxy-options
        self.modules.nixos.dashboard-options
        self.modules.nixos.monitoring-options
      ];

      age.secrets = {
        qbittorrent-webuipw = {
          file = ../../secrets/qbittorrent-webuipw.age;
          owner = "qbittorrent";
        };
        qbittorrent-password.file = ../../secrets/qbittorrent-password.age;
      };

      systemd.services.qbittorrent.serviceConfig.ExecStartPre = lib.mkAfter [
        (lib.getExe applyPasswordScript)
        (lib.getExe applyInterfaceAddressScript)
      ];

      # The media group needs write access for the *arr apps to hardlink downloads.
      nixflix.torrentClients.qbittorrent = {
        enable = true;
        password._secret = config.age.secrets.qbittorrent-password.path;
        inherit torrentingPort;
        # Peer traffic enters the VPN namespace directly. Leave the host firewall closed.
        openFirewall = false;
        serverConfig = {
          Preferences.WebUI = {
            HostHeaderValidation = false;
            Password_PBKDF2 = ''"@ByteArray(PBKDF2_PLACEHOLDER)"'';
            # The host exporter scrapes without WebUI credentials.
            AuthSubnetWhitelistEnabled = true;
            AuthSubnetWhitelist = bridgeHost;
            # Caddy uses the same bridge IP. Honor the forwarded client address so
            # proxied users still have to log in.
            ReverseProxySupportEnabled = true;
            TrustedReverseProxiesList = config.vpnNamespaces.${namespace}.bridgeAddress;
          };
          BitTorrent.Session = {
            # Pause at the limit so the *arr apps can remove the torrent after import
            # without losing track of its download.
            GlobalMaxRatio = 1.0;
            GlobalMaxSeedingMinutes = 2880; # 48 hours
            MaxRatioAction = 0; # 0 = pause torrent (was 3 = remove + delete)
            # qBittorrent needs all three fields to bind to WireGuard. The startup
            # script fills in the current tunnel address.
            Interface = "wg0";
            InterfaceName = "wg0";
            InterfaceAddress = "WG_INTERFACE_ADDRESS_PLACEHOLDER";
          };
        };
      };

      dashboard.services.qbittorrent = {
        group = "Downloads";
        name = "qBittorrent";
        icon = "qbittorrent.png";
        description = "Torrent client";
        widget = {
          type = "qbittorrent";
          url = "http://${config.vpn.address}:${toString webuiPort}";
          username = "admin";
          password = "{{HOMEPAGE_VAR_QBITTORRENT_PASSWORD}}";
        };
      };

      reverseProxy.services.qbittorrent = {
        host = "torrent.${domain}";
        # Local connections bypass PREROUTING. Caddy must use the namespace's bridge address.
        upstream = "${config.vpn.address}:${toString webuiPort}";
      };

      # Run the exporter on the host so Prometheus can reach it over Tailscale.
      systemd.services.prometheus-qbittorrent-exporter = {
        description = "Prometheus qBittorrent exporter";
        wantedBy = [ "multi-user.target" ];
        after = [
          "qbittorrent.service"
          "${namespace}.service"
        ];
        serviceConfig = {
          ExecStart = lib.getExe' pkgs.prometheus-qbittorrent-exporter "qbit-exp";
          Environment = [
            "QBITTORRENT_BASE_URL=http://${config.vpn.address}:${toString webuiPort}"
            "QBITTORRENT_USERNAME=admin"
            "QBITTORRENT_PASSWORD=ignored"
            "EXPORTER_PORT=${toString exporterPort}"
            # The dashboard's torrent list requires per-torrent metrics.
            "ENABLE_HIGH_CARDINALITY=true"
            "ENABLE_INCREASED_CARDINALITY=true"
          ];
          DynamicUser = true;
          Restart = "on-failure";
          RestartSec = 10;
        };
      };

      monitoring.exporters.qbittorrent.port = exporterPort;
      monitoring.dashboards.qbittorrent = {
        # The packaged fork uses different metric names. Take its dashboard from the same source.
        json = "${pkgs.prometheus-qbittorrent-exporter.src}/grafana/dashboard.json";
      };

      # Accept inbound on the BT port via the WG interface so DHT replies
      # (UDP) and any outbound-initiated peer connections aren't dropped by
      # the namespace's default-DROP INPUT chain after conntrack expires.
      nixflix.vpn = {
        allowedTCPPorts = [ torrentingPort ];
        allowedUDPPorts = [ torrentingPort ];
      };
    };
}
