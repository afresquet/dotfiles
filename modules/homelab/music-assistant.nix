{ self, ... }:
{
  flake.modules.nixos.music-assistant =
    let
      dataDir = "/var/lib/music-assistant";
    in
    {
      imports = [
        self.modules.nixos.podman
        self.modules.nixos.caddy
        self.modules.nixos.dashboard
      ];

      # Plays the Navidrome library on the speakers: AirPlay (the HomePod) and
      # Sonos. The Navidrome account and the speakers are set up in its UI
      # (README §12). The official image, not the nixpkgs module: it updates
      # along with the Home Assistant container, whose integration has to keep
      # up with its version, and unstable's module (stable's Music Assistant is
      # behind) needs a newer Avahi module than the Pi's.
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

      # The ports nixpkgs' module opens for it: the stream port the speakers
      # fetch the audio from, and AirPlay's (libraop's audio and timing use
      # random high UDP ports). Plus its web UI and API, so the apps reach it at
      # home without Tailscale.
      networking.firewall = {
        allowedTCPPorts = [
          8095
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

      reverseProxy.services.music-assistant.upstream = "127.0.0.1:8095";

      dashboard.services.music-assistant = {
        group = "Media";
        name = "Music Assistant";
        icon = "music-assistant.png";
        description = "Music on the speakers";
      };
    };
}
