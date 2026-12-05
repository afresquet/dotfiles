# Prometheus, Grafana and Loki: exporters and dashboards declared on the Pi
# (nixos), the server stack on the Mac mini (darwin), which reads the Pi's
# declarations through piConfig.
{
  inputs,
  self,
  config,
  ...
}:
let
  inherit (config.meta) ports;
in
{
  flake.modules.nixos.monitoring =
    { lib, config, ... }:
    let
      cfg = config.monitoring;
    in
    {
      imports = [
        self.modules.nixos.monitoring-options
        self.modules.nixos.caddy
        self.modules.nixos.dashboard
      ];

      options.monitoring.serverHost = lib.mkOption {
        type = lib.types.str;
        example = "100.64.0.5";
        description = ''
          Tailnet host (IP or MagicDNS name) running Prometheus + Grafana + Loki.
          Caddy proxies grafana.<domain> and prometheus.<domain> to it and
          Alloy ships logs to its Loki.
        '';
      };

      config = {
        # ───────────────────────── Reverse proxy to Mac ─────────────────────────
        # When the Mac Mini is running Prometheus + Grafana, expose them under
        # the same <service>.<domain> scheme as everything else by proxying through
        # Caddy on the Pi.
        reverseProxy.services = {
          grafana = {
            upstream = "${cfg.serverHost}:${toString ports.grafana}";
          };
          prometheus = {
            upstream = "${cfg.serverHost}:${toString ports.prometheus}";
          };
        };

        dashboard.services = {
          grafana = {
            group = "System";
            name = "Grafana";
            icon = "grafana.png";
            description = "Metrics dashboards";
            # Homepage's grafana widget only does basic auth (username+password,
            # base64'd into Authorization: Basic). Grafana service-account tokens
            # want Bearer auth, so we use the admin user's real password instead.
            # `version: 2` is required for Grafana > 10.4 (we're on 13).
            widget = {
              type = "grafana";
              version = 2;
              url = "https://${config.reverseProxy.services.grafana.host}";
              username = "admin";
              password = "{{HOMEPAGE_VAR_GRAFANA_PASSWORD}}";
            };
          };
          prometheus = {
            group = "System";
            name = "Prometheus";
            icon = "prometheus.png";
            description = "Metrics database";
            widget = {
              type = "prometheus";
              url = "https://${config.reverseProxy.services.prometheus.host}";
            };
          };
        };

        # ───────────────────────── Firewall ─────────────────────────
        # Derived from the contributed exporter ports so service modules don't
        # have to remember to open firewall holes — declaring an exporter is
        # enough.
        networking.firewall.interfaces.tailscale0.allowedTCPPorts = map (e: e.port) (
          lib.attrValues config.monitoring.exporters
        );

        # ───────────────────────── systemd accounting ─────────────────────────
        # CPU/memory/IO/task accounting per unit so systemd_exporter and cAdvisor
        # report the most data.
        systemd.settings.Manager = {
          DefaultCPUAccounting = true;
          DefaultMemoryAccounting = true;
          DefaultIOAccounting = true;
          DefaultTasksAccounting = true;
        };
      };
    };

  flake.modules.darwin.monitoring =
    {
      lib,
      config,
      pkgs,
      ...
    }:
    {
      imports = [
        inputs.agenix.darwinModules.default
        self.modules.darwin.daemon-users
      ];

      options.monitoring = {
        bindAddress = lib.mkOption {
          type = lib.types.str;
          default = "0.0.0.0";
          readOnly = true;
          description = ''
            Address Prometheus / Grafana / Loki bind to. Default exposes them
            on the tailnet so Caddy on the Pi can reverse-proxy them and log
            shippers can reach Loki.
          '';
        };

        # prometheus.nix, grafana.nix and loki.nix contribute their datasource
        # yaml through this (and their users through daemonUsers), so each
        # daemon's wiring stays in its own file.

        datasources = lib.mkOption {
          type = lib.types.attrsOf lib.types.path;
          default = { };
          internal = true;
          description = ''
            Grafana datasource provisioning files contributed by the daemon files,
            keyed by base filename (the resulting path is `datasources/<key>.yaml`).
          '';
        };
      };

      config = {
        # The Pi declares its exporters, dashboards and probe URLs; the server
        # stack here reads them from its evaluated config.
        _module.args.piConfig = self.nixosConfigurations.Home-Server.config;

        # HA's long-lived access token; Prometheus reads it via bearer_token_file
        # in the home-assistant scrape job (see prometheus.nix).
        age.secrets.home-assistant-llat = {
          file = ../../../secrets/home-assistant-llat.age;
          owner = "prometheus";
        };

        # Grafana admin password; read by `export-grafana-dashboard` to round-trip
        # UI edits via the Grafana HTTP API.
        age.secrets.grafana-password = {
          file = ../../../secrets/grafana-password.age;
          owner = config.system.primaryUser;
        };

        # Round-trip dashboard edits made in Grafana's UI back into the flake.
        # Lives here (with the rest of the Grafana wiring) rather than in the
        # mac-mini host config because it's only useful where Grafana runs.
        environment.systemPackages = [ pkgs.export-grafana-dashboard ];
      };
    };
}
