{ self, ... }:
{
  flake.modules.nixos.jellyfin =
    _:
    let
      # Fixed: services.jellyfin has no port option.
      port = 8096;
    in
    {
      imports = [
        self.modules.nixos.media-group
        self.modules.nixos.caddy
        self.modules.nixos.dashboard
      ];

      users.users.jellyfin.extraGroups = [ "media" ];

      systemd.services.jellyfin.unitConfig.RequiresMountsFor = [ "/mnt/hdd" ];

      services.jellyfin = {
        enable = true;
        openFirewall = true;
      };

      reverseProxy.services.jellyfin = {
        upstream = "127.0.0.1:${toString port}";
      };

      dashboard.services.jellyfin = {
        group = "Media";
        name = "Jellyfin";
        icon = "jellyfin.png";
        description = "Media server";
        widget = {
          type = "jellyfin";
          url = "http://127.0.0.1:${toString port}";
          key = "{{HOMEPAGE_VAR_JELLYFIN_API_KEY}}";

          enableBlocks = true;
          enableNowPlaying = true;
        };
      };
    };
}
