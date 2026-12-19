{ self, ... }:
{
  flake.modules.nixos.aurral =
    { config, pkgs, ... }:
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

      assertions = [
        {
          assertion = pkgs.aurral.version == "3.2.0";
          message = "aurral: the Pi's nixpkgs now has Aurral ${pkgs.aurral.version}; if it is 3.4.0+ (date-dependent test fixed in lklynet/aurral#2578), drop the doCheck override in modules/homelab/aurral.nix";
        }
      ];

      age.secrets = {
        aurral-api-key.file = ../../secrets/aurral-api-key.age;
        aurral-password.file = ../../secrets/aurral-password.age;
      };

      nixflix.aurral = {
        enable = true;
        # 3.2.0's test suite has a case that assumes the current date and now
        # fails (NixOS/nixpkgs#600581), so Hydra has no build of it on 26.11
        # and building it here fails in checkPhase.
        package = pkgs.aurral.overrideAttrs { doCheck = false; };
        apiKey._secret = config.age.secrets.aurral-api-key.path;
        settings.users.afresquet = {
          role = "admin";
          password._secret = config.age.secrets.aurral-password.path;
        };
      };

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
