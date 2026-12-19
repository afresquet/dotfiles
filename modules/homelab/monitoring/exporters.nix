{
  flake.modules.nixos.monitoring =
    { pkgs, ... }:
    let
      ports = {
        process = 9256;
        blackbox = 9115;
        cadvisor = 8085;
      };
    in
    {
      services.prometheus.exporters = {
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
        # Podman stores --rm containers in volatile metadata that cAdvisor's
        # Podman collector misses. Use the systemd cgroups instead.
        extraOptions = [ "-podman=unix:///dev/null" ];
      };

      monitoring.exporters = {
        process.port = ports.process;
        cadvisor = {
          port = ports.cadvisor;
          # With split cgroups the parent systemd unit includes the container's usage.
          metricRelabelConfigs = [
            {
              source_labels = [ "id" ];
              regex = "/system\\.slice/podman-(.+)\\.service";
              target_label = "name";
              replacement = "\${1}";
            }
          ];
        };
        blackbox.port = ports.blackbox;
      };

      monitoring.dashboards = {
        node-exporter-full.id = 1860;
        cadvisor.id = 14282;
        blackbox.id = 13659;
      };
    };
}
