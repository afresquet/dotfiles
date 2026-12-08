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

      # Config and state.
      profileDir = "/mnt/hdd/qbittorrent";
      downloadsDir = "/mnt/hdd/downloads/torrents";
      webuiPort = 8080;
      # Peers, TCP and UDP.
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

      # Mullvad assigns a per-key IP via the WireGuard config. Hardcoding it in
      # serverConfig means it goes stale every time the WG key/server changes;
      # discover it from wg0 at startup instead. Runs inside the wg namespace
      # (qbittorrent.service is vpn-confined), so wg0 is the local interface.
      applyInterfaceAddressScript = pkgs.writeShellApplication {
        name = "qbittorrent-apply-interface-address";
        text = ''
          IP=$(${lib.getExe' pkgs.iproute2 "ip"} -j -4 addr show wg0 | ${lib.getExe pkgs.jq} -er '.[0].addr_info[0].local // empty')
          ${lib.getExe pkgs.gnused} -i "s|WG_INTERFACE_ADDRESS_PLACEHOLDER|$IP|" "${configFile}"
        '';
      };

      # Only the host-side bridge IP (used by the host's Prometheus exporter and
      # *arr apps), not the whole /24 that confined containers also share.
      bridgeHost = "${config.vpnNamespaces.${namespace}.bridgeAddress}/32";
    in
    {
      imports = [
        inputs.agenix.nixosModules.default
        self.modules.nixos.vpn
        self.modules.nixos.media-group
        self.modules.nixos.caddy
        self.modules.nixos.dashboard
        self.modules.nixos.monitoring-options
      ];

      users.users.qbittorrent.extraGroups = [ "media" ];

      age.secrets.qbittorrent-webuipw = {
        file = ../../secrets/qbittorrent-webuipw.age;
        owner = "qbittorrent";
        group = "qbittorrent";
      };

      systemd.tmpfiles.rules = [
        "d ${profileDir} 0750 qbittorrent qbittorrent -"
      ];

      systemd.services.qbittorrent = {
        unitConfig.RequiresMountsFor = [ "/mnt/hdd" ];
        serviceConfig = {
          ExecStartPre = lib.mkAfter [
            (lib.getExe applyPasswordScript)
            (lib.getExe applyInterfaceAddressScript)
          ];
          # 0002 → new files are 0664 (group-writable), needed so users in `media`
          # can create hardlinks to qBittorrent's downloads (kernel
          # fs.protected_hardlinks denies link() when the caller can read but not
          # write the source file).
          UMask = "0002";
        };
        vpnConfinement = {
          enable = true;
          vpnNamespace = namespace;
        };
      };

      services.qbittorrent = {
        enable = true;
        inherit profileDir webuiPort torrentingPort;
        # The peer port lives inside the VPN namespace (opened there via
        # vpn.allowed{TCP,UDP}Ports); a hole in the host firewall would go unused.
        openFirewall = false;
        serverConfig = {
          Preferences = {
            "WebUI\\HostHeaderValidation" = false;
            "Downloads\\SavePath" = "${downloadsDir}/";
            "WebUI\\Username" = "admin";
            "WebUI\\Password_PBKDF2" = ''"@ByteArray(PBKDF2_PLACEHOLDER)"'';
            # Skip auth for the host-side wg bridge IP so the prometheus exporter
            # (running on the host) can scrape without credentials. The bridge
            # is internal-only — nothing on the LAN can reach it.
            "WebUI\\AuthSubnetWhitelistEnabled" = true;
            "WebUI\\AuthSubnetWhitelist" = bridgeHost;
            # Caddy dials from the bridge address too, which would let everyone
            # it proxies for skip the login. As a trusted proxy its requests
            # are judged by the client address it forwards instead.
            "WebUI\\ReverseProxySupportEnabled" = true;
            "WebUI\\TrustedReverseProxiesList" = config.vpnNamespaces.${namespace}.bridgeAddress;
          };
          BitTorrent = {
            # Stop seeding once either condition is met. Action = pause (not
            # remove): the *arr apps warn loudly if qBittorrent removes torrents
            # behind their back, because it desyncs their internal bookkeeping.
            # Let each *arr's own "Remove Completed Downloads" setting clean up
            # paused torrents via the qBittorrent API after a successful import.
            # Disk usage stays flat regardless because /downloads is hardlinked
            # into /media — both paths share the same inode.
            "Session\\GlobalMaxRatio" = 1.0;
            "Session\\GlobalMaxSeedingMinutes" = 2880; # 48 hours
            "Session\\MaxRatioAction" = 0; # 0 = pause torrent (was 3 = remove + delete)
            # Bind BitTorrent traffic to the WireGuard interface inside the VPN
            # namespace. Without all three, qBittorrent silently falls back to
            # binding nothing — and DHT/peer traffic never goes out through
            # Mullvad. The InterfaceAddress placeholder is substituted at
            # service start by applyInterfaceAddressScript (above), so rotating
            # WG keys / Mullvad servers no longer requires editing this file.
            "Session\\Interface" = "wg0";
            "Session\\InterfaceName" = "wg0";
            "Session\\InterfaceAddress" = "WG_INTERFACE_ADDRESS_PLACEHOLDER";
          };
        };
      };

      dashboard.services.qbittorrent = {
        group = "Downloads";
        name = "qBittorrent";
        icon = "qbittorrent.png";
        description = "Torrent client (Mullvad)";
        widget = {
          type = "qbittorrent";
          url = "http://${config.vpn.address}:${toString webuiPort}";
          username = "admin";
          password = "{{HOMEPAGE_VAR_QBITTORRENT_PASSWORD}}";
        };
      };

      reverseProxy.services.qbittorrent = {
        host = "torrent.${domain}";
        # When confined to the VPN namespace, caddy can't reach 127.0.0.1:<port>
        # (vpn-confinement only DNATs PREROUTING traffic). Proxy via the
        # namespace's bridge-side address instead.
        upstream = "${config.vpn.address}:${toString webuiPort}";
      };

      # ─── Monitoring ───
      # esanchezm/prometheus-qbittorrent-exporter scrapes the qBittorrent WebUI
      # API. It runs in the host namespace (not the wg one) so the firewall
      # interface for monitoring (tailscale0) is reachable; it dials qBittorrent
      # via the wg bridge address. The auth-bypass on the bridge subnet means
      # we don't need to plumb the WebUI password through another agenix secret
      # (the existing one stores a PBKDF2 hash, not the plaintext we'd need).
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
            # Auth bypass on the wg bridge subnet means any password is accepted.
            "QBITTORRENT_PASSWORD=ignored"
            "EXPORTER_PORT=${toString exporterPort}"
            # Expose `qbittorrent_torrent_info` and friends. These are
            # high-cardinality (one series per torrent) but the matching
            # dashboard's torrent-list panels need them. ~hundreds of series
            # max for a typical home setup — well within Prometheus's noise floor.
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
        # Nixpkgs `prometheus-qbittorrent-exporter` ships martabal's fork
        # (binary `qbit-exp`), not caseyscarborough's — different metric set,
        # so the grafana.com dashboards (14708, 15116) have broken panels.
        # The matching dashboard ships in the fork's source.
        json = "${pkgs.prometheus-qbittorrent-exporter.src}/grafana/dashboard.json";
      };

      vpnNamespaces.${namespace} = {
        portMappings = [
          {
            from = webuiPort;
            to = webuiPort;
            protocol = "tcp";
          }
        ];
        # Accept inbound on the BT port via the WG interface so DHT replies
        # (UDP) and any outbound-initiated peer connections aren't dropped by
        # the namespace's default-DROP INPUT chain after conntrack expires.
        vpn = {
          allowedTCPPorts = [ torrentingPort ];
          allowedUDPPorts = [ torrentingPort ];
        };
      };
    };
}
