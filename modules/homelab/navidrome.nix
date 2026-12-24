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
        self.modules.nixos.proxy-options
        self.modules.nixos.dashboard-options
      ];

      age.secrets.navidrome-password.file = ../../secrets/navidrome-password.age;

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
          EnableInsightsCollector = false;
          TranscodingCacheSize = "512MB";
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
