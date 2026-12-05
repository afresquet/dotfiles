{
  flake.modules.nixos.monitoring =
    { pkgs, ... }:
    let

      ports = {
        node = 9100;
        systemd = 9558;
        smartctl = 9633;
        process = 9256;
        blackbox = 9115;
        # cAdvisor's default 8080 collides with qBittorrent's web UI.
        cadvisor = 8085;
      };
    in
    {
      services.prometheus.exporters = {
        node = {
          enable = true;
          listenAddress = "0.0.0.0";
          port = ports.node;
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
          port = ports.systemd;
        };

        smartctl = {
          enable = true;
          listenAddress = "0.0.0.0";
          port = ports.smartctl;
        };

        process = {
          enable = true;
          listenAddress = "0.0.0.0";
          port = ports.process;
          settings.process_names = [
            {
              name = "{{.Comm}}";
              cmdline = [ ".+" ];
            }
          ];
        };

        blackbox = {
          enable = true;
          listenAddress = "0.0.0.0";
          port = ports.blackbox;
          configFile = pkgs.writeText "blackbox.yml" (
            builtins.toJSON {
              modules = {
                http_2xx = {
                  prober = "http";
                  timeout = "5s";
                  http = {
                    preferred_ip_protocol = "ip4";
                    valid_status_codes = [ ];
                  };
                };
              };
            }
          );
        };
      };

      services.cadvisor = {
        enable = true;
        listenAddress = "0.0.0.0";
        port = ports.cadvisor;
        # No podman factory: it reads container metadata from c/storage's
        # containers.json, but oci-containers runs everything with --rm, so
        # podman records them in volatile-containers.json and the factory
        # fails on every container each minute ("Failed to create existing
        # container"). The raw factory still tracks each
        # podman-<name>.service cgroup, which the relabel below uses.
        extraOptions = [ "-podman=unix:///dev/null" ];
      };

      monitoring.exporters = {
        node.port = ports.node;
        systemd.port = ports.systemd;
        smartctl.port = ports.smartctl;
        process.port = ports.process;
        cadvisor = {
          port = ports.cadvisor;
          # podman containers are launched with `--cgroups=split` (see each
          # oci-containers entry), which puts the container payload as a child
          # of `/system.slice/podman-<name>.service`. The parent cgroup then
          # aggregates total container resources, and this relabel turns the
          # cgroup id into a friendly `name=<container>` label.
          metricRelabelConfigs = [
            {
              source_labels = [ "id" ];
              regex = "/system\\.slice/podman-(.+)\\.service";
              target_label = "name";
              replacement = "\${1}";
            }
          ];
        };
        # Blackbox is included so the Mac knows its port; the Mac generates
        # the special "use blackbox to probe URLs" job structure separately.
        blackbox.port = ports.blackbox;
      };

      monitoring.dashboards = {
        node-exporter-full.id = 1860;
        cadvisor.id = 14282;
        blackbox.id = 13659;
      };
    };
}
