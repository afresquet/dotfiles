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
  flake.modules.nixos.proxy-options =
    { lib, config, ... }:
    let
      cfg = config.reverseProxy;
    in
    {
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

        hostnames = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          readOnly = true;
          default = lib.concatMap (svc: [ svc.host ] ++ svc.aliases) (lib.attrValues cfg.services);
          description = "Every hostname Caddy serves.";
        };
      };

    };

  flake.modules.nixos.cloudflare-acme = { lib, config, ... }: {
    imports = [ inputs.agenix.nixosModules.default ];

    # DNS validation keeps the listeners private and avoids a custom Caddy build.
    age.secrets.cloudflare-dns.file = lib.mkDefault ../../secrets/cloudflare-dns.age;
    security.acme = {
      acceptTerms = true;
      defaults = {
        dnsProvider = "cloudflare";
        environmentFile = config.age.secrets.cloudflare-dns.path;
        # Pi-hole answers for the domain locally.
        dnsResolver = "1.1.1.1:53";
      };
    };
  };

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
        self.modules.nixos.cloudflare-acme
        self.modules.nixos.proxy-options
        self.modules.nixos.monitoring-options
      ];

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

        security.acme.certs.${domain} = {
          domain = "*.${domain}";
          extraDomainNames = [ domain ];
        };

        services.caddy = {
          enable = true;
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

        monitoring.exporters.caddy.port = metricsPort;
      };
    };
}
