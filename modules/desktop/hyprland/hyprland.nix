{ config, self, ... }:
let
  inherit (config) meta;
in
{
  flake.modules.homeManager.hyprland =
    {
      lib,
      config,
      pkgs,
      ...
    }:
    let
      cfg = config.hyprland;
    in
    {
      imports = [
        self.modules.homeManager.cliphist
        self.modules.homeManager.firefoxpwa
        self.modules.homeManager.rofi
        self.modules.homeManager.swaync
        self.modules.homeManager.hyprlock
        self.modules.homeManager.swayosd
        self.modules.homeManager.zen-browser
        self.modules.homeManager.ghostty
        self.modules.homeManager.rex-rune
      ];

      options.hyprland.monitors = lib.mkOption {
        description = "Outputs in left-to-right order; workspace keybinds number them from 1.";
        default = [ ];
        type = lib.types.listOf (
          lib.types.submodule {
            options = {
              name = lib.mkOption { type = lib.types.str; };
              width = lib.mkOption { type = lib.types.int; };
              height = lib.mkOption { type = lib.types.int; };
              refreshRate = lib.mkOption { type = lib.types.float; };
              x = lib.mkOption { type = lib.types.int; };
              y = lib.mkOption { type = lib.types.int; };
              scale = lib.mkOption {
                type = lib.types.either lib.types.str lib.types.number;
                default = "auto";
              };
              enable = lib.mkOption { type = lib.types.bool; };
            };
          }
        );
      };

      config = {
        stylix.cursor = {
          package = pkgs.bibata-cursors-black-corners;
          name = "Bibata-Modern-Classic-Black-Corners";
          size = 24;
        };

        wayland.windowManager.hyprland = {
          enable = true;

          configType = "lua";

          settings =
            let
              inherit (lib.generators) mkLuaInline;

              menuBar = lib.getExe pkgs.waybar;
              awww = lib.getExe pkgs.awww;

              startupCommands = [
                "/run/wrappers/bin/gnome-keyring-daemon --start --components=secrets"

                "${awww}-daemon"
                "${awww} img ${meta.wallpaper} -t none"

                menuBar
              ];
            in
            {
              monitor = builtins.map (
                monitor:
                if monitor.enable then
                  {
                    output = monitor.name;
                    mode = "${toString monitor.width}x${toString monitor.height}@${toString monitor.refreshRate}";
                    position = "${toString monitor.x}x${toString monitor.y}";
                    inherit (monitor) scale;
                  }
                else
                  {
                    output = monitor.name;
                    disabled = true;
                  }
              ) cfg.monitors;

              # Stylix owns the colors, shadows and background in this same Lua table.
              config = {
                general = {
                  border_size = 2;
                  gaps_in = 4;
                  gaps_out = 8;
                  layout = "dwindle";
                  resize_on_border = true;
                };
                decoration = {
                  rounding = 10;
                  blur = {
                    enabled = true;
                    xray = true;
                  };
                };
                animations.enabled = false;
                input = {
                  kb_layout = meta.keyboard.layout;
                  kb_variant = meta.keyboard.variant;
                  kb_options = meta.keyboard.options;
                  touchpad = {
                    natural_scroll = true;
                    scroll_factor = 0.5;
                  };
                };
                misc.disable_splash_rendering = true;
                dwindle = {
                  preserve_split = true;
                  force_split = 2;
                };
                ecosystem.no_update_news = true;
                xwayland.force_zero_scaling = true;
              };

              env = {
                _args = [
                  "XCURSOR_SIZE"
                  "24"
                ];
              };

              gesture = {
                fingers = 4;
                direction = "horizontal";
                action = "workspace";
              };

              on = {
                _args = [
                  "hyprland.start"
                  (mkLuaInline (
                    "function()\n"
                    + lib.concatMapStringsSep "\n" (cmd: "  hl.exec_cmd(${builtins.toJSON cmd})") startupCommands
                    + "\n\n  hl.on(\"window.open\", function(window)\n"
                    + "    if window.class == \"BambuStudio\" then\n"
                    + "      hl.dispatch(hl.dsp.focus({ workspace = \"name:bambu-studio\" }))\n"
                    + "    end\n"
                    + "  end)"
                    + "\nend"
                  ))
                ];
              };

              # Ignore fully transparent pixels so gaps between Waybar pills stay clear.
              layer_rule = [
                {
                  match.namespace = "^(waybar|rofi|swaync-control-center|swaync-notification-window|swayosd|logout_dialog)$";
                  blur = true;
                  ignore_alpha = 0.3;
                }
              ];
            };
        };

        services.hyprpolkitagent.enable = true;

        services.playerctld.enable = true;
      };
    };
}
