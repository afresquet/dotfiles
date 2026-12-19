{ config, ... }:
let
  inherit (config) meta;
in
{
  flake.modules.nixos.sddm =
    {
      lib,
      config,
      pkgs,
      ...
    }:
    let
      cfg = config.sddm;

      cursors = pkgs.bibata-cursors-black-corners;

      # The Stylix palette of the home config, which NixOS cannot read.
      flavor = "mocha";
      accent = "mauve";
    in
    {
      options.sddm = {
        greeterEnvironment = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [ ];
        };
      };

      config = {
        services.displayManager.sddm = {
          enable = true;
          wayland.enable = true;
          package = pkgs.kdePackages.sddm;
          theme = "catppuccin-${flavor}-${accent}";
          settings = {
            # NixOS only sets a cursor for the default Breeze theme; without one
            # the greeter has no pointer at all.
            Theme = {
              CursorTheme = "Bibata-Modern-Classic-Black-Corners";
              CursorSize = 24;
            };
            # The SDDM daemon doesn't get the session's XCURSOR_PATH, so point the
            # greeter at the system icon dir explicitly.
            General.GreeterEnvironment = lib.concatStringsSep "," (
              [ "XCURSOR_PATH=/run/current-system/sw/share/icons" ] ++ cfg.greeterEnvironment
            );
          };
        };

        environment.systemPackages = [
          (pkgs.catppuccin-sddm.override {
            inherit flavor accent;
            inherit (meta) font;
            background = meta.wallpaper;
            loginBackground = true;
          })
          cursors
        ];
      };
    };
}
