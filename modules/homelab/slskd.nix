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
        self.modules.nixos.caddy
        self.modules.nixos.dashboard
      ];

      age.secrets = lib.genAttrs [ "slskd-password" "slskd-api-key" "soulseek-password" ] (name: {
        file = ../../secrets/${name}.age;
      });

      # Confined to the VPN namespace (nixflix.vpn), so Soulseek peer traffic
      # exits via Mullvad. Mullvad doesn't forward ports, so inbound peer
      # connections from the open internet won't reach it; outbound-initiated
      # transfers still work, with fewer peers. It shares the music library
      # (Lidarr's root folder), which is what gets past the leecher rules most
      # users set ("reject users sharing <N files").
      nixflix.slskd = {
        enable = true;
        username = "afresquet";
        password = secret "slskd-password";
        apiKey = secret "slskd-api-key";
        # Downloads go under nixflix.downloadsDir (slskd/complete and
        # slskd/incomplete), on the HDD so a big haul cannot fill the root
        # partition.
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
