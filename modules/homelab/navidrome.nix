{ self, ... }:
{
  flake.modules.nixos.navidrome =
    { lib, config, ... }:
    let
      inherit (config.navidrome) port;
    in
    {
      imports = [
        self.modules.nixos.media-group
        self.modules.nixos.caddy
        self.modules.nixos.dashboard
      ];

      # For Explo, which talks to Navidrome directly.
      options.navidrome.port = lib.mkOption {
        type = lib.types.port;
        default = 4533;
        readOnly = true;
      };

      config = {
        users.users.navidrome.extraGroups = [ "media" ];

        systemd.services.navidrome.unitConfig.RequiresMountsFor = [ "/mnt/hdd" ];

        services.navidrome = {
          enable = true;
          openFirewall = false;
          settings = {
            Address = "127.0.0.1";
            Port = port;
            # The arr aspect creates it as root:media 2775, hence the media
            # group above.
            MusicFolder = "/mnt/hdd/media/music";
            # Anonymous telemetry — off by default in the module but make it
            # explicit here so a future upstream flip doesn't silently turn it on.
            EnableInsightsCollector = false;
          };
        };

        reverseProxy.services.navidrome = {
          upstream = "127.0.0.1:${toString port}";
        };

        dashboard.services.navidrome = {
          group = "Media";
          name = "Navidrome";
          icon = "navidrome.png";
          description = "Music streaming (Subsonic)";
        };
      };
    };
}
