{
  flake.modules.homeManager.hyprland = { lib, config, ... }: {
    options.hyprland.workspaces = lib.mkOption {
      type = lib.types.attrsOf (
        lib.types.submodule {
          options = {
            icon = lib.mkOption {
              type = lib.types.str;
              description = "Icon Waybar shows for the workspace.";
            };
            extraRules = lib.mkOption {
              type = lib.types.attrsOf lib.types.anything;
              default = { };
              example.monitor = "DP-1";
              description = ''
                Extra `hl.workspace_rule` fields for this workspace. Field
                names use the Lua API spelling (underscores), not the legacy
                hyprlang hyphens.
              '';
            };
          };
        }
      );
      default = { };
    };

    config = {
      hyprland.workspaces = {
        browser.icon = "";
        file-manager.icon = "";
        terminal.icon = "";
        discord.icon = "";
        steam.icon = "";
        obsidian.icon = "";
        telegram.icon = "";
        whatsapp.icon = "";
        _1password.icon = "";
        twitter.icon = "";
        music.icon = "󰝚";
        bambu-studio.icon = "";
        rex.icon = "󱙺";
      };

      wayland.windowManager.hyprland.settings = {
        workspace_rule = lib.mapAttrsToList (
          name: ws: { workspace = "name:${name}"; } // ws.extraRules
        ) config.hyprland.workspaces;

        # MakerWorld links bypass the workspace launch binding.
        window_rule = [
          {
            match.class = "^BambuStudio$";
            workspace = "name:bambu-studio";
          }
        ];
      };
    };
  };
}
