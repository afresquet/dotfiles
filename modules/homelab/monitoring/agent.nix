{ self, config, ... }:
let
  inherit (config.meta) ports tailnet;
in
{
  flake.modules.nixos.monitoring-agent =
    {
      lib,
      config,
      ...
    }:
    let
      cfg = config.monitoring;
      host = config.networking.hostName;

      exporterPorts = {
        node = 9100;
        systemd = 9558;
        smartctl = 9633;
        alloy = 9080;
      };
    in
    {
      imports = [ self.modules.nixos.monitoring-options ];

      options.monitoring.targetHost = lib.mkOption {
        type = lib.types.str;
        readOnly = true;
        default = "${lib.toLower host}.${tailnet}";
        description = "MagicDNS name used for scrape targets and instance selectors.";
      };

      options.monitoring.serverHost = lib.mkOption {
        type = lib.types.str;
        example = "100.64.0.5";
        description = ''
          Tailnet host (IP or MagicDNS name) running Prometheus + Grafana + Loki.
          Alloy ships logs to its Loki, and the Pi's Caddy proxies
          grafana.<domain> and prometheus.<domain> to it.
        '';
      };

      config = {
        services.prometheus.exporters = {
          node = {
            enable = true;
            listenAddress = "0.0.0.0";
            port = exporterPorts.node;
            enabledCollectors = [
              "systemd"
              "processes"
              "logind"
              "interrupts"
              "ksmd"
              "mountstats"
              "network_route"
              "tcpstat"
              "thermal_zone"
            ];
          };

          systemd = {
            enable = true;
            listenAddress = "0.0.0.0";
            port = exporterPorts.systemd;
          };

          smartctl = {
            enable = true;
            listenAddress = "0.0.0.0";
            port = exporterPorts.smartctl;
          };
        };

        services.alloy = {
          enable = true;
          extraFlags = [
            "--server.http.listen-addr=0.0.0.0:${toString exporterPorts.alloy}"
            "--disable-reporting"
          ];
        };

        # Alloy reads every .alloy file in /etc/alloy as one configuration, so
        # other aspects add their sources next to this one and forward to
        # loki.write.mac.
        environment.etc."alloy/config.alloy".text = ''
          loki.relabel "journal" {
            forward_to = []

            rule {
              source_labels = ["__journal__systemd_unit"]
              target_label  = "unit"
            }

            rule {
              source_labels = ["__journal_priority_keyword"]
              target_label  = "level"
            }
          }

          loki.process "journal" {
            forward_to = [loki.write.mac.receiver]

            stage.drop {
              expression          = "SQLite error.*SHOW server_version"
              drop_counter_reason = "sqlite_probe_noise"
            }

            stage.drop {
              expression          = "tail: /var/log/pihole/FTL\\.log: file truncated"
              drop_counter_reason = "pihole_log_rotation"
            }
          }

          loki.source.journal "systemd" {
            max_age       = "12h"
            relabel_rules = loki.relabel.journal.rules
            labels        = {
              job  = "systemd-journal",
              host = "${host}",
            }
            forward_to = [loki.process.journal.receiver]
          }

          loki.write "mac" {
            endpoint {
              url = "http://${cfg.serverHost}:${toString ports.loki}/loki/api/v1/push"
            }
          }
        '';

        monitoring.exporters = lib.mapAttrs (_: port: { inherit port; }) exporterPorts;

        networking.firewall.interfaces.tailscale0.allowedTCPPorts = map (e: e.port) (
          lib.filter (e: e.address == null) (lib.attrValues cfg.exporters)
        );

        systemd.settings.Manager = {
          DefaultCPUAccounting = true;
          DefaultMemoryAccounting = true;
          DefaultIOAccounting = true;
          DefaultTasksAccounting = true;
        };

        monitoring.alerts =
          let
            instance = ''instance="${cfg.targetHost}:${toString cfg.exporters.node.port}"'';
          in
          {
            "${lib.toLower host}-down" = {
              title = "${host} is unreachable";
              expr = ''up{job="node", ${instance}} == 0 or absent(up{job="node", ${instance}})'';
              description = "Prometheus can't scrape ${host}'s node exporter: the machine is off, offline or off the tailnet.";
            };
            "${lib.toLower host}-disk-missing" = {
              title = "${host} root disk metrics missing";
              description = "Check node_exporter and the root filesystem collector.";
              expr = ''absent(node_filesystem_avail_bytes{${instance},mountpoint="/"}) or absent(node_filesystem_size_bytes{${instance},mountpoint="/"})'';
            };
            "${lib.toLower host}-disk" = {
              title = "${host} is running out of disk";
              expr = ''node_filesystem_avail_bytes{${instance}, fstype=~"ext4|vfat|xfs|btrfs"} / node_filesystem_size_bytes < 0.1'';
              for = "30m";
              description = "Less than 10% free on {{ $labels.mountpoint }}.";
            };
          };
      };
    };
}
