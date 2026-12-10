{ self, ... }:
{
  flake.modules.nixos.navidrome =
    { config, ... }:
    let
      inherit (config.nixflix.navidrome.settings) Port;
    in
    {
      imports = [
        self.modules.nixos.nixflix
        self.modules.nixos.caddy
        self.modules.nixos.dashboard
      ];

      age.secrets.navidrome-password.file = ../../secrets/navidrome-password.age;

      # Serves Lidarr's root folder, /mnt/hdd/media/music (nixflix adds
      # Aurral's library as a second one).
      nixflix.navidrome = {
        enable = true;
        # The admin nixflix logs in with. Mutable (the default): the password
        # is only set when nixflix creates the user.
        users.Afresquet = {
          userName = "afresquet";
          isAdmin = true;
          password._secret = config.age.secrets.navidrome-password.path;
        };
        settings = {
          # Anonymous telemetry — off by default in the module but make it
          # explicit here so a future upstream flip doesn't silently turn it on.
          EnableInsightsCollector = false;
        };
      };

      reverseProxy.services.navidrome = {
        upstream = "127.0.0.1:${toString Port}";
      };

      dashboard.services.navidrome = {
        group = "Media";
        name = "Navidrome";
        icon = "navidrome.png";
        description = "Music streaming (Subsonic)";
      };
    };
}
