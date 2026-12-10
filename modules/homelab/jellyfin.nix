{ self, ... }:
{
  flake.modules.nixos.jellyfin =
    { config, ... }:
    let
      # Fixed: Jellyfin takes its port from its own network.xml.
      port = 8096;
    in
    {
      imports = [
        self.modules.nixos.nixflix
        self.modules.nixos.caddy
        self.modules.nixos.dashboard
      ];

      age.secrets = {
        jellyfin-api-key.file = ../../secrets/jellyfin-api-key.age;
        jellyfin-admin-password.file = ../../secrets/jellyfin-admin-password.age;
      };

      # Libraries are derived from the enabled *arr apps (Shows, Movies,
      # Music), on the same folders as before. Plugins stay managed in the UI:
      # nixflix only removes the ones it installed.
      nixflix.jellyfin = {
        enable = true;
        # The key nixflix's own setup services use, stored as "nixflix";
        # Homepage keeps its own.
        apiKey._secret = config.age.secrets.jellyfin-api-key.path;
        # The admin nixflix and Seerr log in with. Mutable (the default): an
        # existing user is left alone, only created when missing. Undeclared
        # users are kept as they are.
        users.Alvaro = {
          policy.isAdministrator = true;
          password._secret = config.age.secrets.jellyfin-admin-password.path;
        };
        # The Apple TV and phones use it straight over the LAN, not only
        # through Caddy. nixflix writes network.xml on every start, binding
        # to localhost unless told otherwise.
        openFirewall = true;
        network = {
          localNetworkAddresses = [ ];
          knownProxies = [ "127.0.0.1" ];
        };
        libraries.Books = {
          collectionType = "books";
          paths = [ "${config.nixflix.mediaDir}/books" ];
        };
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
