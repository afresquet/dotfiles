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
    { config, ... }:
    let
      cfg = config.monitoring;
    in
    {
      imports = [
        self.modules.nixos.monitoring-agent
        self.modules.nixos.caddy
        self.modules.nixos.dashboard
      ];

      config = {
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
            # Homepage only supports basic auth here, so a Grafana bearer token won't work.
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
      };
    };

  flake.modules.nixos.monitoring-server =
    {
      lib,
      config,
      ...
    }:
    {
      imports = [
        inputs.agenix.nixosModules.default
        self.modules.nixos.primary-user
      ];

      options.monitoring = {
        bindAddress = lib.mkOption {
          type = lib.types.str;
          default = "0.0.0.0";
          readOnly = true;
          description = ''
            Address Prometheus / Grafana / Loki bind to. Firewall restricts access to the tailnet so Caddy on the Pi can reverse-proxy them and log
            shippers can reach Loki.
          '';
        };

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
        _module.args.piConfig = self.nixosConfigurations.Home-Server.config;

        age.secrets.home-assistant-llat = {
          file = ../../../secrets/home-assistant-llat.age;
          owner = "prometheus";
        };

        age.secrets.grafana-password = {
          file = ../../../secrets/grafana-password.age;
          owner = config.system.primaryUser;
        };

        networking.firewall.interfaces.tailscale0.allowedTCPPorts = [
          ports.grafana
          ports.prometheus
          ports.loki
        ];
      };
    };
}
