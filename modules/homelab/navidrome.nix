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

      # Serves Aurral's library, /mnt/hdd/media/music.
      nixflix.navidrome = {
        enable = true;
        # The admin nixflix logs in with. Mutable (the default): the password
        # is only set when nixflix creates the user.
        users.Afresquet = {
          userName = "afresquet";
          isAdmin = true;
          password._secret = config.age.secrets.navidrome-password.path;
        };
        # Subsonic apps use it straight over the LAN too, so it plays at home
        # without Tailscale; nixflix binds it to localhost unless told otherwise.
        openFirewall = true;
        settings = {
          # Anonymous telemetry — off by default in the module but make it
          # explicit here so a future upstream flip doesn't silently turn it on.
          EnableInsightsCollector = false;
          Address = "0.0.0.0";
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
