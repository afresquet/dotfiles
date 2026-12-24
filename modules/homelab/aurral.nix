{ self, ... }:
{
  flake.modules.nixos.aurral =
    { config, ... }:
    let
      inherit (config.nixflix.aurral) port libraryDir;
    in
    {
      imports = [
        self.modules.nixos.nixflix
        self.modules.nixos.slskd
        self.modules.nixos.proxy-options
        self.modules.nixos.dashboard-options
      ];

      age.secrets = {
        aurral-api-key.file = ../../secrets/aurral-api-key.age;
        aurral-password.file = ../../secrets/aurral-password.age;
      };

      nixflix.aurral = {
        enable = true;
        apiKey._secret = config.age.secrets.aurral-api-key.path;
        settings.users.afresquet = {
          role = "admin";
          password._secret = config.age.secrets.aurral-password.path;
        };
      };

      systemd.services.aurral.unitConfig.RequiresMountsFor = [ "/mnt/hdd" ];

      # Exclude rotating playlists from the permanent Navidrome and Jellyfin libraries.
      systemd.tmpfiles.settings.aurral = {
        "${libraryDir}/.ndignore"."f+".argument = "_flows/";
        "${libraryDir}/.ignore"."f+".argument = "_flows/";
      };

      reverseProxy.services.aurral.upstream = "127.0.0.1:${toString port}";

      dashboard.services.aurral = {
        group = "Media";
        name = "Aurral";
        icon = "aurral.png";
        description = "Music discovery and requests";
      };
    };
}
