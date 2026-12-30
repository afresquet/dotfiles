{ self, ... }:
{
  flake.modules.nixos.music-assistant =
    let
      dataDir = "/var/lib/music-assistant";
      port = 8095;
    in
    {
      imports = with self.modules.nixos; [
        podman
        proxy-options
        dashboard-options
      ];

      virtualisation.oci-containers.containers.music-assistant = {
        image = "ghcr.io/music-assistant/server:latest";
        volumes = [ "${dataDir}:/data" ];
        extraOptions = [
          # Speaker discovery is mDNS, and the speakers connect back to it.
          "--network=host"
          "--cgroups=split"
        ];
      };

      systemd.tmpfiles.rules = [ "d ${dataDir} 0750 root root -" ];

      networking.firewall.interfaces.end0 = {
        allowedUDPPorts = [ 5353 ];
        allowedTCPPorts = [
          port
          8097
          5000
          7000
        ];
        allowedUDPPortRanges = [
          {
            from = 32768;
            to = 65535;
          }
        ];
      };

      reverseProxy.services.music-assistant.upstream = "127.0.0.1:${toString port}";

      dashboard.services.music-assistant = {
        group = "Media";
        name = "Music Assistant";
        icon = "music-assistant.png";
        description = "Music on the speakers";
      };
    };
}
