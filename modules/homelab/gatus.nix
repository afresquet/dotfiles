{ config, self, ... }:
let
  inherit (config.meta) piAddress ports;
  inherit (self.nixosConfigurations.Home-Server.config.reverseProxy) services;
  probe = name: url: {
    inherit name url;
    interval = "1m";
    conditions = [ "[STATUS] == 200" ];
    alerts = [ { type = "telegram"; } ];
  };
in
{
  flake.modules.nixos.gatus = { config, ... }: {
    imports = [ self.modules.nixos.agent-telegram ];
    services.gatus = {
      enable = true;
      environmentFile = config.age.secrets.agent-telegram.path;
      settings = {
        web = {
          address = "127.0.0.1";
          port = 8088;
        };
        alerting.telegram = {
          token = "\${TELEGRAM_BOT_TOKEN}";
          id = "\${TELEGRAM_CHAT_ID}";
          # Telegram must still resolve during a Pi-hole outage.
          client.dns-resolver = "udp://1.1.1.1:53";
          default-alert = {
            failure-threshold = 3;
            success-threshold = 2;
            send-on-resolved = true;
          };
        };
        endpoints = [
          (probe "Grafana" "https://${services.grafana.host}/api/health")
          (probe "Prometheus" "https://${services.prometheus.host}/-/ready")
          (probe "Loki" "http://${piAddress}:${toString ports.loki}/ready")
          (probe "Home Assistant" "https://${services.home-assistant.host}/")
        ];
      };
    };
  };
}
