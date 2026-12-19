{ self, config, ... }:
let
  inherit (config.meta) ports;
in
{
  flake.modules.darwin.monitoring =
    {
      lib,
      config,
      pkgs,
      piConfig,
      ...
    }:
    let
      cfg = config.monitoring;
      port = ports.prometheus;
      dataDir = "/var/lib/prometheus";
      retention = "90d";
      scrapeInterval = "15s";
      inherit (piConfig.monitoring) targetHost;

      piExporters = piConfig.monitoring.exporters;

      # Blackbox takes the target as a query parameter and needs its own scrape job.
      blackboxPort = piExporters.blackbox.port;

      # Share jobs across hosts so dashboards can filter by instance. Bearer
      # tokens belong to individual services on the Pi.
      otherHosts = map (name: self.nixosConfigurations.${name}.config) cfg.hosts;
      jobs =
        lib.foldl'
          (
            acc:
            { address, exporters }:
            lib.foldlAttrs (
              acc: name: exp:
              acc
              // {
                ${name} = (acc.${name} or exp) // {
                  targets = (acc.${name}.targets or [ ]) ++ [ "${address}:${toString exp.port}" ];
                };
              }
            ) acc exporters
          )
          { }
          (
            [
              {
                address = targetHost;
                exporters = lib.filterAttrs (n: _: n != "blackbox") piExporters;
              }
            ]
            ++ map (c: {
              address = c.monitoring.targetHost;
              exporters = lib.filterAttrs (_: e: e.bearerTokenFile == null) c.monitoring.exporters;
            }) otherHosts
          );

      hostsToProbe = lib.concatMap (
        svc: lib.optional (svc.probePath != null) "https://${svc.host}${svc.probePath}"
      ) (lib.attrValues piConfig.reverseProxy.services);

      prometheusConfig = pkgs.writeText "prometheus.yml" (builtins.toJSON cfg.scrapeConfig);
    in
    {
      options.monitoring.scrapeConfig = lib.mkOption {
        type = lib.types.raw;
        readOnly = true;
        description = "Prometheus configuration shared with the validation check.";
        default = {
          global = {
            scrape_interval = scrapeInterval;
            external_labels.monitor = "mac-mini";
          };

          scrape_configs = [
            {
              job_name = "prometheus";
              static_configs = [ { targets = [ "127.0.0.1:${toString port}" ]; } ];
            }
          ]
          ++ lib.mapAttrsToList (
            name: exp:
            {
              job_name = name;
              metrics_path = exp.metricsPath;
              static_configs = [ { inherit (exp) targets; } ];
              metric_relabel_configs = exp.metricRelabelConfigs;
            }
            // lib.optionalAttrs (exp.bearerTokenFile != null) {
              bearer_token_file = exp.bearerTokenFile;
            }
          ) jobs
          ++ lib.optional (hostsToProbe != [ ]) {
            job_name = "blackbox";
            metrics_path = "/probe";
            params.module = [ "http_2xx" ];
            static_configs = [ { targets = hostsToProbe; } ];
            relabel_configs = [
              {
                source_labels = [ "__address__" ];
                target_label = "__param_target";
              }
              {
                source_labels = [ "__param_target" ];
                target_label = "instance";
              }
              {
                target_label = "__address__";
                replacement = "${targetHost}:${toString blackboxPort}";
              }
            ];
          }
          ++ cfg.extraScrapeConfigs;
        };
      };

      options.monitoring.hosts = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ ];
        example = [ "Dad-Server" ];
        description = ''
          nixosConfigurations besides the Pi (which is always monitored) whose
          exporters Prometheus scrapes and whose alerts Grafana evaluates. They
          import monitoring-agent.
        '';
      };

      options.monitoring.extraScrapeConfigs = lib.mkOption {
        type = lib.types.listOf (lib.types.attrsOf lib.types.anything);
        default = [ ];
        description = "Additional Prometheus scrape_configs for non-Pi targets scraped directly by this host.";
      };

      config = {
        daemonUsers.prometheus = {
          uid = 480;
          dirs = [ dataDir ];
          logs = [
            "/var/log/prometheus.log"
            "/var/log/prometheus.err"
          ];
        };

        monitoring.datasources.prometheus = pkgs.writeText "prometheus-datasource.yaml" ''
          apiVersion: 1
          # Drop any pre-existing entry first; if it was provisioned before we
          # pinned a UID, Grafana refuses to update it ("data source not found"
          # by UID, but name conflicts on insert).
          deleteDatasources:
            - { name: Prometheus, orgId: 1 }
          datasources:
            - name: Prometheus
              uid: prometheus
              type: prometheus
              access: proxy
              url: http://127.0.0.1:${toString port}
              isDefault: true
        '';

        launchd.daemons.prometheus.serviceConfig = {
          Label = "com.prometheus.prometheus";
          UserName = "prometheus";
          GroupName = "prometheus";
          # launchd can start before /nix mounts. Use the system shell to wait for
          # the executable so launchd doesn't penalize repeated startup failures.
          ProgramArguments =
            let
              exe = lib.getExe' pkgs.prometheus "prometheus";
            in
            [
              "/bin/sh"
              "-c"
              ''
                /bin/wait4path "$0"
                exec "$0" "$@"
              ''
              exe
              "--config.file=${prometheusConfig}"
              "--storage.tsdb.path=${dataDir}"
              "--storage.tsdb.retention.time=${retention}"
              "--web.listen-address=${cfg.bindAddress}:${toString port}"
              "--web.external-url=https://${piConfig.reverseProxy.services.prometheus.host}/"
            ];
          WorkingDirectory = dataDir;
          RunAtLoad = true;
          KeepAlive = true;
          ThrottleInterval = 60;
          StandardOutPath = "/var/log/prometheus.log";
          StandardErrorPath = "/var/log/prometheus.err";
        };
      };
    };
}
