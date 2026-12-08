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
  flake.modules.nixos.caddy =
    { lib, config, ... }:
    let
      cfg = config.reverseProxy;
      inherit (config.services.caddy) logDir;
      # Tailnet-only Caddy listener exposing /metrics. The admin endpoint
      # (port 2019) stays bound to localhost for security.
      metricsPort = 9101;
    in
    {
      imports = [
        inputs.agenix.nixosModules.default
        self.modules.nixos.monitoring-options
      ];

      options.reverseProxy = {
        services = lib.mkOption {
          type = lib.types.attrsOf (
            lib.types.submodule (
              { name, ... }:
              {
                options = {
                  host = lib.mkOption {
                    type = lib.types.str;
                    default = "${name}.${domain}";
                    description = "Hostname the service responds to (Host header).";
                  };
                  upstream = lib.mkOption {
                    type = lib.types.str;
                    description = "Upstream address:port caddy proxies to.";
                  };
                  aliases = lib.mkOption {
                    type = lib.types.listOf lib.types.str;
                    default = [ ];
                    description = ''
                      Extra hostnames that should resolve to this service. The
                      certificate covers `*.${domain}` and `${domain}` only.
                    '';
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

        # For Pi-hole, which resolves them to the Pi.
        hostnames = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          readOnly = true;
          default = lib.concatMap (svc: [ svc.host ] ++ svc.aliases) (lib.attrValues cfg.services);
          description = "Every hostname Caddy serves.";
        };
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
        # Only reachable over the tailnet. Port 80 only redirects to HTTPS.
        networking.firewall.interfaces.tailscale0.allowedTCPPorts = [
          80
          443
        ];

        # A wildcard certificate through Cloudflare's DNS, so nothing needs to
        # be reachable from the internet. Caddy can't do DNS challenges
        # without a plugin, which means a custom build (compiled on the Pi);
        # lego comes from the binary cache.
        age.secrets.cloudflare-dns.file = ../../secrets/cloudflare-dns.age;
        security.acme = {
          acceptTerms = true;
          certs.${domain} = {
            domain = "*.${domain}";
            extraDomainNames = [ domain ];
            dnsProvider = "cloudflare";
            environmentFile = config.age.secrets.cloudflare-dns.path;
            # Ask Cloudflare's resolver whether the challenge record is up:
            # the Pi's own resolver is Pi-hole, which answers for the domain
            # locally.
            dnsResolver = "1.1.1.1:53";
          };
        };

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
              lib.nameValuePair svc.host {
                serverAliases = svc.aliases;
                useACMEHost = domain;
                extraConfig = "reverse_proxy ${svc.upstream}";
              }
            ) cfg.services
            # Dedicated tailnet-only listener for /metrics. The Caddy admin
            # endpoint (2019) stays localhost-only; this exposes just metrics.
            # Skip access logging so 15s Prometheus scrapes don't spam Loki.
            // {
              ":${toString metricsPort}" = {
                logFormat = lib.mkForce "";
                extraConfig = "metrics /metrics";
              };
            };
        };

        # Contribute Caddy's metrics endpoint to the monitoring registry so the
        # Mac-side Prometheus scrapes it without the monitoring module needing
        # to know about Caddy.
        monitoring.exporters.caddy.port = metricsPort;
      };
    };
}
