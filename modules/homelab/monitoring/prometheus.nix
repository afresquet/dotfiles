{ self, config, ... }:
let
  inherit (config.meta) ports tailnet;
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
      # The machine running the exporters, by its full MagicDNS name: the Mac
      # doesn't apply the tailnet search domain, and Pi-hole answers the short
      # name from the Pi's hosts file (127.0.0.2).
      targetHost = "home-server.${tailnet}";

      # Pi declares its exporters via piConfig.monitoring.exporters; the Mac just
      # generates one scrape job per entry.
      piExporters = piConfig.monitoring.exporters;

      # Blackbox is a probing exporter (uses /probe with target params), not a
      # plain /metrics scrape. Pull it out so we can build its job specially.
      blackboxPort = piExporters.blackbox.port;

      # One job per exporter name, with a target on every host that runs it:
      # the Pi's first, then the monitoring.hosts', which join the Pi's jobs so
      # dashboards pick them by instance. An exporter with a bearer token is
      # the Pi's alone (the token is for its service).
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
              address = "${lib.toLower c.networking.hostName}.${tailnet}";
              exporters = lib.filterAttrs (_: e: e.bearerTokenFile == null) c.monitoring.exporters;
            }) otherHosts
          );

      # What blackbox probes over HTTP: each Pi service's reverseProxy.services
      # entry (probePath = null skips one). DNS resolution happens on the Pi,
      # where blackbox runs, so any hostname Pi-hole serves works.
      hostsToProbe = lib.concatMap (
        svc: lib.optional (svc.probePath != null) "https://${svc.host}${svc.probePath}"
      ) (lib.attrValues piConfig.reverseProxy.services);

      prometheusConfig = pkgs.writeText "prometheus.yml" (
        builtins.toJSON {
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
          # One job per /metrics-style exporter the Pi contributes. Each entry
          # carries its own port, metricsPath, optional bearer auth, and any
          # metric_relabel_configs (e.g. cAdvisor's name-from-cgroup synthesis).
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
          # Special-case the blackbox job: it scrapes blackbox's /probe with each
          # probe URL passed as a target parameter.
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
        }
      );
    in
    {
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
          # /bin/sh + wait4path wrapper: Determinate Nix mounts /nix from its
          # own APFS volume via a separate launchd job, so at boot xpcproxy
          # can hit ENOENT on the /nix/store binary, exit 78 instantly, and
          # land the daemon in launchd's penalty box (where KeepAlive stops
          # rescuing it). Wrapping in /bin/sh — always present pre-mount —
          # lets us block on wait4path until /nix actually appears, then exec.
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
          # Retained as defense-in-depth for *genuine* crashes — the wait4path
          # wrapper handles the pre-mount race that originally pushed this
          # daemon into the penalty box.
          ThrottleInterval = 60;
          StandardOutPath = "/var/log/prometheus.log";
          StandardErrorPath = "/var/log/prometheus.err";
        };
      };
    };
}
