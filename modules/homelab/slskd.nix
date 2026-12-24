{ self, ... }:
{
  flake.modules.nixos.slskd =
    { lib, config, ... }:
    let
      secret = name: { _secret = config.age.secrets.${name}.path; };
    in
    {
      imports = [
        self.modules.nixos.nixflix
        self.modules.nixos.vpn
        self.modules.nixos.proxy-options
        self.modules.nixos.dashboard-options
      ];

      age.secrets = lib.genAttrs [ "slskd-password" "slskd-api-key" "soulseek-password" ] (name: {
        file = ../../secrets/${name}.age;
      });

      # Mullvad doesn't forward inbound connections, so transfers depend on reachable peers.
      nixflix.slskd = {
        enable = true;
        username = "afresquet";
        password = secret "slskd-password";
        apiKey = secret "slskd-api-key";
        settings = {
          soulseek = {
            username = "valaxor";
            password = secret "soulseek-password";
          };
          retention = {
            search = 60;
            # Two weeks, in minutes.
            transfers.download = lib.genAttrs [ "succeeded" "errored" "cancelled" "failed" ] (_: 20160);
          };
        };
      };
      # Accept inbound Soulseek peer port on wg0 — needed so DHT-like
      # outbound-initiated transfers don't drop after conntrack expires.
      nixflix.vpn.allowedTCPPorts = [ config.nixflix.slskd.settings.soulseek.listen_port ];

      reverseProxy.services.slskd = {
        upstream = "${config.vpn.address}:${toString config.nixflix.slskd.settings.web.port}";
      };

      dashboard.services.slskd = {
        group = "Downloads";
        name = "slskd";
        icon = "slskd.png";
        description = "Soulseek client";
      };
    };
}
