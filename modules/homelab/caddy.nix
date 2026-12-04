{ self, ... }:
{
  flake.modules.nixos.caddy =
    {
      lib,
      config,
      ...
    }:
    let
      cfg = config.reverseProxy;
      inherit (config.services.caddy) logDir;
      # Tailnet-only Caddy listener exposing /metrics. The admin endpoint
      # (port 2019) stays bound to localhost for security.
      metricsPort = 9101;
    in
    {
      imports = [
        self.modules.nixos.monitoring-options
      ];

      options.reverseProxy.services = lib.mkOption {
        type = lib.types.attrsOf (
          lib.types.submodule (
            { name, ... }:
            {
              options = {
                host = lib.mkOption {
                  type = lib.types.str;
                  default = "${name}.home-server";
                  description = "Hostname the service responds to (Host header).";
                };
                upstream = lib.mkOption {
                  type = lib.types.str;
                  description = "Upstream address:port caddy proxies to.";
                };
                aliases = lib.mkOption {
                  type = lib.types.listOf lib.types.str;
                  default = [ ];
                  description = "Extra hostnames that should resolve to this service.";
                };
                probePath = lib.mkOption {
                  type = lib.types.nullOr lib.types.str;
                  default = "/";
                  description = ''
                    Path the blackbox HTTP probe should hit (relative to host).
                    Set to `null` to opt out of probing (e.g. if the service has
                    no health-checkable endpoint or self-probing creates a loop).
                    Override per-service when `/` doesn't return a 2xx/3xx (e.g.
                    Pi-hole's UI lives under `/admin/`).
                  '';
                };
              };
            }
          )
        );
        default = { };
        description = "Reverse-proxied services keyed by an internal name.";
      };

      # Caddy creates its access logs 0600 whatever the unit's umask, and Alloy
      # reads them through the caddy group. The default path with a mode added,
      # for every vhost, whichever aspect declares it.
      options.services.caddy.virtualHosts = lib.mkOption {
        type = lib.types.attrsOf (
          lib.types.submodule (
            { config, ... }:
            {
              logFormat = ''
                output file ${logDir}/access-${lib.replaceStrings [ "/" " " ] [ "_" "_" ] config.hostName}.log {
                  mode 0640
                }
              '';
            }
          )
        );
      };

      config = {
        # Port 80 is only reachable over the tailnet.
        networking.firewall.interfaces.tailscale0.allowedTCPPorts = [ 80 ];

        services.caddy = {
          enable = true;
          # `servers { metrics }` is a global option (not per-vhost) that turns
          # on HTTP request metric collection across all servers Caddy runs.
          # Without it, only Caddy's own runtime metrics would be exposed.
          globalConfig = ''
            servers {
              metrics
            }
          '';
          virtualHosts =
            lib.mapAttrs' (
              _name: svc:
              lib.nameValuePair "http://${lib.concatStringsSep ", http://" ([ svc.host ] ++ svc.aliases)}" {
                extraConfig = "reverse_proxy ${svc.upstream}";
              }
            ) cfg.services
            # Dedicated tailnet-only listener for /metrics. The Caddy admin
            # endpoint (2019) stays localhost-only; this exposes just metrics.
            // {
              ":${toString metricsPort}".extraConfig = "metrics /metrics";
            };
        };

        # Contribute Caddy's metrics endpoint to the monitoring registry so the
        # Mac-side Prometheus scrapes it without the monitoring module needing
        # to know about Caddy.
        monitoring.exporters.caddy.port = metricsPort;
      };
    };
}
