{
  inputs,
  self,
  config,
  ...
}:
let
  inherit (config) meta;
in
{
  flake.modules.nixos.pihole =
    {
      lib,
      config,
      pkgs,
      ...
    }:
    let
      dataDir = "/var/lib/pihole";
      adminPort = 8081;
      proxyHostnames = config.reverseProxy.hostnames;

      # Forward only this tailnet's names to MagicDNS so Caddy can resolve its upstreams.
      tailnetDnsConf = pkgs.writeText "tailnet-magicdns.conf" ''
        server=/${meta.tailnet}/100.100.100.100
      '';
    in
    {
      imports = [
        self.modules.nixos.podman
        inputs.agenix.nixosModules.default
        self.modules.nixos.caddy
        self.modules.nixos.dashboard
        self.modules.nixos.monitoring-options
      ];

      age.secrets.pihole-webpassword.file = ../../secrets/pihole-webpassword.age;

      # Rootful Podman shares host UIDs. The image default would give Pi-hole
      # the primary user's identity. Pin a dedicated UID at evaluation time.
      users = {
        users.pihole = {
          isSystemUser = true;
          group = "pihole";
          uid = 400;
          home = dataDir;
          description = "Pi-hole";
        };
        groups.pihole.gid = 400;
      };

      services.resolved.enable = false;

      networking.firewall = {
        allowedTCPPorts = [ 53 ];
        allowedUDPPorts = [ 53 ];
      };

      systemd.tmpfiles.rules = [
        "d ${dataDir} 0755 root root -"
        "d ${dataDir}/etc-pihole 0755 pihole pihole -"
        # FTL runs as PIHOLE_UID/PIHOLE_GID and needs to update gravity.db.
        # Also takes over files left by the image's default uid 1000 (the
        # primary user) and by older root-running images.
        "Z ${dataDir}/etc-pihole - pihole pihole -"
        "d ${dataDir}/etc-dnsmasq.d 0755 root root -"
        "C+ ${dataDir}/etc-dnsmasq.d/99-tailnet-magicdns.conf 0644 root root - ${tailnetDnsConf}"
        # Keep the generated environment file alive until Podman reads it.
        "d /run/pihole 0755 root root -"
      ];

      # Caddy resolves its upstreams through Pi-hole during startup.
      systemd.services.caddy = {
        after = [ "podman-pihole.service" ];
        wants = [ "podman-pihole.service" ];
      };

      systemd.services.podman-pihole.restartTriggers = [
        tailnetDnsConf
        (pkgs.writeText "pihole-proxy-hosts" (lib.concatStringsSep "\n" proxyHostnames))
      ];

      # Rebuild DNS records from the current tailnet IP on each container start.
      # Restart podman-pihole after reenrolling the node if its address changes.
      systemd.services.pihole-dns-hosts = {
        description = "Render Pi-hole local A records from current tailscale IP";
        # Let the oneshot exit so the next container start refreshes the records.
        requiredBy = [ "podman-pihole.service" ];
        before = [ "podman-pihole.service" ];
        after = [ "tailscaled.service" ];
        path = [ pkgs.tailscale ];
        serviceConfig.Type = "oneshot";
        script = ''
          install -d -m 0755 /run/pihole
          for _ in $(seq 1 30); do
            ip=$(tailscale ip -4 2>/dev/null | head -n1) || ip=""
            [ -n "$ip" ] && break
            sleep 1
          done
          if [ -z "$ip" ]; then
            echo "tailscale never returned an IPv4 address" >&2
            exit 1
          fi
          umask 077
          entries=""
          for host in ${lib.escapeShellArgs proxyHostnames}; do
            [ -n "$entries" ] && entries+=";"
            entries+="$ip $host"
          done
          printf 'FTLCONF_dns_hosts=%s\n' "$entries" > /run/pihole/dns-hosts.env
        '';
      };
      reverseProxy.services.pihole = {
        upstream = "127.0.0.1:${toString adminPort}";
        # Pi-hole 6 returns 403 on /, the UI lives under /admin/.
        probePath = "/admin/";
      };

      dashboard.services.pihole = {
        group = "Network";
        name = "Pi-hole";
        href = "https://${config.reverseProxy.services.pihole.host}/admin/";
        icon = "pi-hole.png";
        description = "DNS sinkhole";
        widget = {
          type = "pihole";
          url = "http://127.0.0.1:${toString adminPort}";
          version = 6;
          key = "{{HOMEPAGE_VAR_PIHOLE_API_KEY}}";
        };
      };

      services.prometheus.exporters.pihole = {
        enable = true;
        listenAddress = "0.0.0.0";
        port = 9617;
        piholeHostname = "127.0.0.1";
        piholePort = adminPort;
      };

      # Reuse the admin secret under the environment variable the exporter expects.
      systemd.services.pihole-exporter-env =
        let
          renderEnv = pkgs.writeShellApplication {
            name = "pihole-exporter-env";
            runtimeInputs = [
              pkgs.coreutils
              pkgs.gnused
            ];
            text = ''
              install -d -m 0700 /run/pihole-exporter
              pw=$(sed -n 's/^FTLCONF_webserver_api_password=//p' ${lib.escapeShellArg config.age.secrets.pihole-webpassword.path} | head -n1)
              if [ -z "$pw" ]; then
                echo "FTLCONF_webserver_api_password not found in pihole-webpassword secret" >&2
                exit 1
              fi
              umask 077
              tmp=/run/pihole-exporter/env.tmp
              printf 'PIHOLE_PASSWORD=%s\n' "$pw" > "$tmp"
              mv -f "$tmp" /run/pihole-exporter/env
            '';
          };
        in
        {
          description = "Translate Pi-hole web password into PIHOLE_PASSWORD env";
          requiredBy = [ "prometheus-pihole-exporter.service" ];
          before = [ "prometheus-pihole-exporter.service" ];
          serviceConfig = {
            Type = "oneshot";
            ExecStart = lib.getExe renderEnv;
          };
        };

      systemd.services.prometheus-pihole-exporter.serviceConfig.EnvironmentFile =
        "/run/pihole-exporter/env";

      monitoring.exporters.pihole.port = 9617;
      monitoring.dashboards.pihole = {
        id = 10176;
        # The dashboard expects percentages, but this exporter returns daily counts.
        extraFilter = ''
          walk(
            if type == "object"
               and ((.targets // []) | any(
                 .expr // "" |
                 (test("\\bpihole_querytypes\\b") or
                  (test("\\bpihole_forward_destinations\\b") and (test("response") | not)))
               ))
            then
                (.fieldConfig.defaults.unit = "short")
              | (if has("yaxes") then .yaxes |= map(.format = "short") else . end)
            else . end
          )
        '';
      };

      virtualisation.oci-containers.containers.pihole = {
        image = "docker.io/pihole/pihole:latest";
        autoStart = true;
        ports = [
          "53:53/tcp"
          "53:53/udp"
          "127.0.0.1:${toString adminPort}:80/tcp"
        ];
        volumes = [
          "${dataDir}/etc-pihole:/etc/pihole"
          "${dataDir}/etc-dnsmasq.d:/etc/dnsmasq.d"
        ];
        environment = {
          TZ = config.time.timeZone;
          PIHOLE_UID = toString config.users.users.pihole.uid;
          PIHOLE_GID = toString config.users.groups.pihole.gid;
          FTLCONF_dns_upstreams = "1.1.1.1;1.0.0.1";
          FTLCONF_dns_listeningMode = "all";
          # Pi-hole 6 ignores /etc/dnsmasq.d/*.conf unless this is on. Without
          # it our 99-tailnet-magicdns.conf forwarder is silently unread, and
          # *.<tailnet>.ts.net queries from the host return nothing → Caddy
          # can't resolve its hostname upstreams.
          FTLCONF_misc_etc_dnsmasq_d = "true";
        };
        environmentFiles = [
          config.age.secrets.pihole-webpassword.path
          "/run/pihole/dns-hosts.env"
        ];
        extraOptions = [
          "--cap-add=NET_ADMIN"
          # Place the container payload inside the podman-pihole.service cgroup
          # so cAdvisor's per-unit metrics reflect actual container resources.
          "--cgroups=split"
        ];
      };
    };
}
