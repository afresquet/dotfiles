{ self, inputs, ... }:
{
  flake.modules.nixos.aurral =
    {
      lib,
      config,
      modulesPath,
      ...
    }:
    let
      inherit (config.nixflix.aurral) port;
    in
    {
      # Unstable's module, which nixflix targets: stable's only exposes
      # DOWNLOAD_FOLDER to the sandbox, not the LIBRARY_FOLDER nixflix sets.
      disabledModules = [ "services/misc/aurral.nix" ];
      imports = [
        "${inputs.nixpkgs}/nixos/modules/services/misc/aurral.nix"
        self.modules.nixos.nixflix
        self.modules.nixos.slskd
        self.modules.nixos.caddy
        self.modules.nixos.dashboard
      ];

      assertions = [
        {
          assertion =
            !lib.hasInfix "LIBRARY_FOLDER" (builtins.readFile "${modulesPath}/services/misc/aurral.nix");
          message = "aurral: the Pi's nixpkgs (${lib.trivial.release}) now has an Aurral module that exposes LIBRARY_FOLDER; drop the unstable module import (and aurral from the unstable overlay in home-server.nix, if its version is 3.1+) in modules/homelab/aurral.nix";
        }
      ];

      age.secrets = {
        aurral-api-key.file = ../../secrets/aurral-api-key.age;
        aurral-password.file = ../../secrets/aurral-password.age;
      };

      # Music discovery and requests. Nixflix wires it to Prowlarr and slskd
      # and adds its library (/mnt/hdd/media/aurral, which it manages apart
      # from Lidarr's) to Navidrome and Jellyfin. Discovery sources
      # (ListenBrainz) and Flows are set up in its UI.
      nixflix.aurral = {
        enable = true;
        apiKey._secret = config.age.secrets.aurral-api-key.path;
        settings.users.afresquet = {
          role = "admin";
          password._secret = config.age.secrets.aurral-password.path;
        };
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
