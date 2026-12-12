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
        self.modules.nixos.caddy
        self.modules.nixos.dashboard
      ];

      age.secrets = {
        aurral-api-key.file = ../../secrets/aurral-api-key.age;
        aurral-password.file = ../../secrets/aurral-password.age;
      };

      # Music discovery and requests. Nixflix wires it to Prowlarr and slskd
      # and serves its library, /mnt/hdd/media/music, from Navidrome and
      # Jellyfin. Discovery sources (ListenBrainz) and Flows are set up in its
      # UI.
      nixflix.aurral = {
        enable = true;
        apiKey._secret = config.age.secrets.aurral-api-key.path;
        settings.users.afresquet = {
          role = "admin";
          password._secret = config.age.secrets.aurral-password.path;
        };
      };

      # Flows (rotating recommendation playlists) download into _flows inside
      # the library. Keep them out of Navidrome (.ndignore) and Jellyfin
      # (.ignore), so their libraries only hold what was added; Flows are
      # played in Aurral. Aurral skips dot files.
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
