{
  inputs,
  self,
  config,
  ...
}:
let
  inherit (config.meta) domain;
  groupOrder = [
    "Media"
    "Downloads"
    "Network"
    "System"
  ];
in
{
  flake.modules.nixos.dashboard-options = { lib, config, ... }: {
    imports = [ self.modules.nixos.proxy-options ];
    options.dashboard = {
      services = lib.mkOption {
        type = lib.types.attrsOf (
          lib.types.submodule (
            { name, ... }:
            {
              options = {
                group = lib.mkOption {
                  type = lib.types.enum groupOrder;
                  description = "Section the tile appears under.";
                };
                name = lib.mkOption {
                  type = lib.types.str;
                  description = "Display name shown on the tile.";
                };
                href = lib.mkOption {
                  type = lib.types.str;
                  default = "https://${config.reverseProxy.services.${name}.host}/";
                  defaultText = lib.literalExpression "the service's reverseProxy.services host";
                  description = "URL the tile links to.";
                };
                icon = lib.mkOption {
                  type = lib.types.str;
                  description = "Icon name from dashboard-icons (e.g. \"jellyfin.png\").";
                };
                description = lib.mkOption {
                  type = lib.types.str;
                  default = "";
                };
                widget = lib.mkOption {
                  type = lib.types.nullOr (lib.types.attrsOf lib.types.anything);
                  default = null;
                  description = ''
                    Homepage widget config. Use the literal `{{HOMEPAGE_VAR_NAME}}`
                    template syntax for secrets — they're substituted at runtime
                    from the agenix-decrypted environmentFile.
                  '';
                };
              };
            }
          )
        );
        default = { };
        description = ''
          Dashboard tiles, keyed by an internal name. Service modules contribute
          their own entries; the dashboard module groups and renders them.
        '';
      };
    };

  };

  flake.modules.nixos.dashboard =
    {
      lib,
      config,
      pkgs,
      ...
    }:
    let
      cfg = config.dashboard;
      port = 3000;
      statsPort = 61208;
      mini = self.nixosConfigurations.Alvaros-Mac-mini.config.monitoring;
      instance = "${mini.targetHost}:${toString mini.exporters.node.port}";

      servicesByGroup = lib.groupBy (svc: svc.group) (lib.attrValues cfg.services);

      homepageServices = lib.concatMap (
        groupName:
        let
          entries = servicesByGroup.${groupName} or [ ];
        in
        lib.optional (entries != [ ]) {
          ${groupName} = map (svc: {
            ${svc.name} = {
              inherit (svc) href;
              inherit (svc) icon;
              inherit (svc) description;
            }
            // lib.optionalAttrs (svc.widget != null) {
              inherit (svc) widget;
            };
          }) entries;
        }
      ) groupOrder;
    in
    {
      imports = [
        inputs.agenix.nixosModules.default
        self.modules.nixos.caddy
        self.modules.nixos.dashboard-options
      ];

      config = {
        age.secrets.homepage-api-keys.file = ../../secrets/homepage-api-keys.age;
        # No owner/group — homepage-dashboard runs with DynamicUser=true so there's
        # no persistent service user to chown to. Default root:root 0400 works
        # because systemd reads EnvironmentFile= as root before switching uid.

        systemd.services.homepage-mini-stats = {
          wantedBy = [ "multi-user.target" ];
          serviceConfig = {
            ExecStart = "${lib.getExe pkgs.python3} ${./mini-stats.py} ${toString statsPort} https://${config.reverseProxy.services.prometheus.host} ${instance}";
            DynamicUser = true;
            Restart = "on-failure";
          };
        };

        services.homepage-dashboard = {
          enable = true;
          listenPort = port;
          openFirewall = false;
          environmentFiles = [ config.age.secrets.homepage-api-keys.path ];
          allowedHosts = lib.concatStringsSep "," (
            config.reverseProxy.services.dashboard.aliases ++ [ config.reverseProxy.services.dashboard.host ]
          );

          customCSS = builtins.readFile ./dashboard.css;

          settings = {
            title = "Home Server";
            headerStyle = "boxed";
            theme = "dark";
            color = "slate";
            layout = {
              Media = {
                style = "row";
                columns = 4;
              };
              Downloads = {
                style = "row";
                columns = 2;
              };
              Network = {
                style = "row";
                columns = 2;
              };
              System = {
                style = "row";
                columns = 2;
              };
            };
          };

          bookmarks = [
            {
              Admin = [
                {
                  "Tailscale" = [
                    {
                      href = "https://login.tailscale.com/admin/machines";
                      icon = "tailscale.png";
                    }
                  ];
                }
                {
                  "Mullvad" = [
                    {
                      href = "https://mullvad.net/en/account";
                      icon = "mullvad.png";
                    }
                  ];
                }
                {
                  "Livebox" = [
                    {
                      href = "http://192.168.1.1";
                      icon = "mdi-router-wireless";
                    }
                  ];
                }
              ];
            }
          ];

          services = homepageServices;

          widgets = [
            {
              resources = {
                label = "Raspberry Pi";
                cpu = true;
                memory = true;
                disk = [
                  "/"
                ];
              };
            }
            {
              glances = {
                label = "Mac mini";
                href = "https://${config.reverseProxy.services.grafana.host}/";
                url = "http://127.0.0.1:${toString statsPort}";
                version = 4;
                cpu = true;
                mem = true;
                disk = [
                  "/"
                  "/mnt/hdd"
                ];
              };
            }
            {
              datetime.format = {
                dateStyle = "long";
                timeStyle = "short";
                hour12 = false;
              };
            }
          ];
        };

        reverseProxy.services.dashboard = {
          aliases = [ domain ];
          upstream = "127.0.0.1:${toString port}";
        };
      };
    };
}
