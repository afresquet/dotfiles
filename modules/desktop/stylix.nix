{ inputs, config, ... }:
let
  inherit (config) meta;
in
{
  flake.modules.homeManager.stylix =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    {
      imports = [ inputs.stylix.homeModules.stylix ];

      assertions = [
        {
          assertion = config.stylix.release == "26.11";
          message = "stylix: release is now ${config.stylix.release}; if it matches Home Manager (${config.home.version.release}), remove stylix.enableReleaseChecks = false and this assertion in modules/desktop/stylix.nix";
        }
      ];

      # Stylix names its GTK 3 theme (adw-gtk3) for GTK 4 as well, which makes
      # home-manager import that theme's stylesheet too. Left unset, GTK 4 apps
      # keep libadwaita's own, recoloured by the gtk.css Stylix writes.
      gtk.gtk4.theme = lib.mkIf pkgs.stdenv.hostPlatform.isLinux (lib.mkForce null);

      stylix = {
        enable = true;
        # Home Manager master bumped to 27.05 ahead of Stylix master (26.11;
        # nix-community/stylix#2570).
        enableReleaseChecks = false;
        image = meta.wallpaper;
        base16Scheme = "${pkgs.base16-schemes}/share/themes/catppuccin-mocha.yaml";
        polarity = "dark";
        fonts.monospace = {
          name = "${meta.font} Mono";
          package = pkgs.nerd-fonts.hack;
        };
        opacity.terminal = lib.mkDefault 0.85;
        # GTK icon theme; without one, apps like swaync show broken-icon
        # placeholders. Same theme rofi uses.
        icons = lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
          enable = true;
          package = pkgs.papirus-icon-theme;
          dark = "Papirus-Dark";
          light = "Papirus-Light";
        };
        targets = {
          helix.enable = false;
          rofi.enable = false;
          # No home runs River. The pinned target still writes the retired HM settings.
          river.enable = false;
        };
      };
    };
}
