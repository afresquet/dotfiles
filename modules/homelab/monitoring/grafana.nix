{ self, config, ... }:
let
  inherit (config.meta) ports;
in
{
  flake.modules.nixos.monitoring-server =
    {
      lib,
      config,
      pkgs,
      piConfig,
      ...
    }:
    let
      cfg = config.monitoring;
      port = ports.grafana;
      dataDir = "/var/lib/grafana";

      piDashboards = piConfig.monitoring.dashboards;

      # Provisioning can't prompt for datasources. Resolve placeholders while
      # preserving explicit UIDs, including those for Loki.
      fixDashboard = ''
        def mapPlaceholder:
          if test("LOKI") then "loki" else "prometheus" end;

        walk(
          if type == "string" and test("^\\$\\{DS_") then
            mapPlaceholder
          elif type == "object" and has("datasource") then
            .datasource |= (
              if type == "string" and test("^\\$\\{DS_") then mapPlaceholder
              elif type == "object" and ((has("uid") and has("type")) | not) then
                . + { uid: "prometheus", type: "prometheus" }
              else . end
            )
          else . end
        ) | del(.__inputs)
      '';

      grafanaCom = lib.importJSON ./dashboards/grafana-com.json;

      mkDashboard =
        {
          id,
          json,
          name,
          extraFilter,
        }:
        let
          pin =
            grafanaCom.${toString id}
            or (throw "dashboard ${name}: grafana.com dashboard ${toString id} isn't pinned, run `nix run .#update-pins`");
          raw =
            if json != null then
              json
            else
              pkgs.fetchurl {
                url = "https://grafana.com/api/dashboards/${toString id}/revisions/${toString pin.revision}/download";
                inherit (pin) hash;
              };
          filterFile = pkgs.writeText "grafana-dashboard-${name}.jq" "${fixDashboard} | ${extraFilter}";
        in
        pkgs.runCommand "grafana-dashboard-${name}.json"
          {
            nativeBuildInputs = [ pkgs.jq ];
          }
          ''
            # Two-phase: render to a tmp file, then sanity-check the result is a
            # JSON dashboard object before committing to $out. Catches extraFilter
            # mistakes (returning null, an array, dropping the whole document) at
            # build time instead of at Grafana load time, where they'd just be a
            # silent "dashboard not found".
            jq -f ${filterFile} ${raw} > dashboard.json
            jq -e 'type == "object" and has("title") and (has("panels") or has("rows"))' \
              dashboard.json > /dev/null \
              || { echo "dashboard ${name}: post-filter output is not a Grafana dashboard object" >&2; exit 1; }
            mv dashboard.json $out
          '';

      dashboards = pkgs.linkFarm "grafana-dashboards" (
        lib.mapAttrsToList (name: d: {
          name = "${name}.json";
          path = mkDashboard {
            inherit (d) id json extraFilter;
            inherit name;
          };
        }) (piDashboards // cfg.dashboards // cfg.extraDashboards)
      );

      # A firing expression can return zero. Normalize every returned series to
      # one so Grafana tests presence and preserves the labels for each alert.
      alertRules = pkgs.writeText "alert-rules.yaml" (
        builtins.toJSON {
          apiVersion = 1;
          groups = [
            {
              orgId = 1;
              name = "home-server";
              folder = "Home Server";
              interval = "1m";
              rules =
                lib.mapAttrsToList
                  (uid: a: {
                    inherit uid;
                    inherit (a) title for;
                    condition = "B";
                    data = [
                      {
                        refId = "A";
                        relativeTimeRange = {
                          from = 600;
                          to = 0;
                        };
                        datasourceUid = "prometheus";
                        model = {
                          refId = "A";
                          expr = "(${a.expr}) * 0 + 1";
                          instant = true;
                        };
                      }
                      {
                        refId = "B";
                        datasourceUid = "__expr__";
                        model = {
                          refId = "B";
                          type = "threshold";
                          expression = "A";
                          conditions = [
                            {
                              evaluator.type = "gt";
                              evaluator.params = [ 0 ];
                            }
                          ];
                        };
                      }
                    ];
                    noDataState = "OK";
                    execErrState = "Error";
                    annotations = {
                      summary = a.title;
                      inherit (a) description;
                    };
                  })
                  (
                    lib.foldl' (
                      alerts: name: alerts // self.nixosConfigurations.${name}.config.monitoring.alerts
                    ) piConfig.monitoring.alerts cfg.hosts
                  );
            }
          ];
        }
      );

      # Grafana parses contact points even when rule evaluation is disabled.
      alertsEnabled = config.services.grafana.settings.unified_alerting.enabled or true;
      grafanaProvisioning = pkgs.linkFarm "grafana-provisioning" (
        lib.mapAttrsToList (key: path: {
          name = "datasources/${key}.yaml";
          inherit path;
        }) cfg.datasources
        ++ (
          if alertsEnabled then
            lib.mapAttrsToList (key: path: {
              name = "alerting/${key}.yaml";
              inherit path;
            }) (cfg.grafanaAlerting // { rules = alertRules; })
          else
            [
              {
                name = "alerting";
                path = pkgs.emptyDirectory;
              }
            ]
        )
        ++ [
          {
            name = "plugins";
            path = pkgs.emptyDirectory;
          }
          {
            name = "access-control";
            path = pkgs.emptyDirectory;
          }
          {
            name = "dashboards/dashboards.yaml";
            path = pkgs.writeText "dashboards-provider.yaml" ''
              apiVersion: 1
              providers:
                - name: home-server
                  folder: Home Server
                  type: file
                  allowUiUpdates: true
                  options:
                    path: ${dashboards}
            '';
          }
        ]
      );

    in
    {
      options.monitoring = {
        extraDashboards = lib.mkOption {
          type = lib.types.attrsOf (
            lib.types.submodule {
              options = {
                json = lib.mkOption {
                  type = lib.types.nullOr lib.types.path;
                  default = null;
                };
                id = lib.mkOption {
                  type = lib.types.nullOr lib.types.int;
                  default = null;
                };
                extraFilter = lib.mkOption {
                  type = lib.types.str;
                  default = ".";
                };
              };
            }
          );
          default = { };
          description = "Additional Grafana dashboards for non-Pi targets provisioned by this host.";
        };

        grafanaAlerting = lib.mkOption {
          type = lib.types.attrsOf lib.types.path;
          default = { };
          internal = true;
          description = ''
            Extra alerting provisioning files (contact points, notification
            policies), keyed by base filename (`alerting/<key>.yaml`).
          '';
        };

        grafanaEnvironmentFiles = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [ ];
          internal = true;
          description = ''
            `KEY=value` files loaded into Grafana's environment at start, for
            provisioning files to reference as `''${KEY}`.
          '';
        };
      };

      config = {
        services.grafana = {
          enable = true;
          inherit dataDir;
          declarativePlugins = with pkgs.grafanaPlugins; [
            prometheus
            loki
          ];
          settings = {
            # Grafana 13 still ships the built-in Canvas panel.
            "plugin.canvas".as_external = false;
            # Keep the encryption key stable across Grafana upgrades.
            security.secret_key = "$__file{${dataDir}/secret-key}";
            paths = {
              data = "${dataDir}/data";
              logs = "${dataDir}/logs";
              provisioning = grafanaProvisioning;
            };
            server = {
              http_addr = cfg.bindAddress;
              http_port = port;
              domain = piConfig.reverseProxy.services.grafana.host;
              root_url = "https://${piConfig.reverseProxy.services.grafana.host}/";
            };
            users.allow_sign_up = false;
            analytics = {
              reporting_enabled = false;
              check_for_updates = false;
            };
          };
        };
        systemd.services.grafana = {
          unitConfig.ConditionFileNotEmpty = "${dataDir}/secret-key";
          serviceConfig.EnvironmentFile = lib.optionals alertsEnabled cfg.grafanaEnvironmentFiles;
        };
      };
    };
}
