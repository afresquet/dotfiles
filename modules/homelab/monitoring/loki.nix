{ config, ... }:
let
  inherit (config.meta) ports;
in
{
  flake.modules.darwin.monitoring =
    {
      lib,
      config,
      pkgs,
      ...
    }:
    let
      cfg = config.monitoring;
      port = ports.loki;
      dataDir = "/var/lib/loki";
      # 30 days. Longer history costs disk.
      retention = "720h";

      lokiConfig = pkgs.writeText "loki.yml" (
        builtins.toJSON {
          auth_enabled = false;
          server = {
            http_listen_address = cfg.bindAddress;
            http_listen_port = port;
            # gRPC listener stays localhost — only Loki's internal components use
            # it on a single-binary deploy.
            grpc_listen_address = "127.0.0.1";
            grpc_listen_port = 9096;
          };
          common = {
            path_prefix = dataDir;
            storage.filesystem = {
              chunks_directory = "${dataDir}/chunks";
              rules_directory = "${dataDir}/rules";
            };
            replication_factor = 1;
            ring.kvstore.store = "inmemory";
            # Force every internal component (frontend, scheduler, querier, ring,
            # compactor) to advertise/dial 127.0.0.1. Without this Loki picks the
            # host's primary LAN address and the scheduler tries to call back to
            # an interface we never bound gRPC on → "connection refused" tail.
            instance_addr = "127.0.0.1";
          };
          schema_config.configs = [
            {
              from = "2024-01-01";
              store = "tsdb";
              object_store = "filesystem";
              schema = "v13";
              index = {
                prefix = "index_";
                period = "24h";
              };
            }
          ];
          limits_config = {
            retention_period = retention;
            reject_old_samples = true;
            reject_old_samples_max_age = "168h";
            allow_structured_metadata = true;
            # Default ingestion limits (4 MB/s rate, 6 MB burst) make log shippers
            # hit 429s when backfilling existing log files (e.g. the ~50 MB
            # of historical Caddy access logs at first start). Bumped for a
            # single-tenant homelab.
            ingestion_rate_mb = 16;
            ingestion_burst_size_mb = 32;
          };
          compactor = {
            working_directory = "${dataDir}/compactor";
            compaction_interval = "10m";
            retention_enabled = true;
            retention_delete_delay = "2h";
            delete_request_store = "filesystem";
          };
          analytics.reporting_enabled = false;
        }
      );
    in
    {
      daemonUsers.loki = {
        uid = 482;
        dirs = [
          dataDir
          "${dataDir}/chunks"
          "${dataDir}/rules"
          "${dataDir}/compactor"
        ];
        logs = [
          "/var/log/loki.log"
          "/var/log/loki.err"
        ];
      };

      monitoring.datasources.loki = pkgs.writeText "loki-datasource.yaml" ''
        apiVersion: 1
        deleteDatasources:
          - { name: Loki, orgId: 1 }
        datasources:
          - name: Loki
            uid: loki
            type: loki
            access: proxy
            url: http://127.0.0.1:${toString port}
      '';

      launchd.daemons.loki.serviceConfig = {
        Label = "com.grafana.loki";
        UserName = "loki";
        GroupName = "loki";
        # See wait4path rationale on the prometheus daemon.
        ProgramArguments =
          let
            exe = lib.getExe' pkgs.grafana-loki "loki";
          in
          [
            "/bin/sh"
            "-c"
            ''
              /bin/wait4path "$0"
              exec "$0" "$@"
            ''
            exe
            "-config.file=${lokiConfig}"
          ];
        WorkingDirectory = dataDir;
        RunAtLoad = true;
        KeepAlive = true;
        ThrottleInterval = 60;
        StandardOutPath = "/var/log/loki.log";
        StandardErrorPath = "/var/log/loki.err";
      };
    };
}
