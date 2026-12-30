{
  flake.modules.nixos.monitoring =
    { config, ... }:
    {
      # Caddy writes its logs 0640 for its group.
      systemd.services.alloy.serviceConfig.SupplementaryGroups = [ "caddy" ];

      environment.etc."alloy/caddy.alloy".text = ''
        local.file_match "caddy" {
          path_targets = [{
            __path__ = "${config.services.caddy.logDir}/*.log",
            job      = "caddy",
            host     = "${config.networking.hostName}",
          }]
        }

        loki.source.file "caddy" {
          targets    = local.file_match.caddy.targets
          forward_to = [loki.write.server.receiver]
        }
      '';

      monitoring.dashboards.logs.json = ./dashboards/logs.json;
    };
}
