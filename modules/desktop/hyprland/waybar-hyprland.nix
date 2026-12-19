{ self, ... }:
{
  flake.modules.homeManager.waybar-hyprland =
    { lib, config, ... }:
    {
      imports = with self.modules.homeManager; [
        waybar
        hyprland
      ];

      programs.waybar.settings.mainBar = {
        modules-left = [
          "hyprland/workspaces"
          "hyprland/submap"
        ];
        "group/status".modules = lib.mkBefore [ "hyprland/language" ];

        "hyprland/workspaces" = {
          disable-scroll = true;
          warp-on-scroll = false;
          sort-by = "id";
          format = "{icon}";
          format-icons = lib.mapAttrs (_: ws: ws.icon) config.hyprland.workspaces;
        };
        "hyprland/submap" = {
          format = "󰘳 {}";
          tooltip = false;
        };
        "hyprland/language" = {
          format = "󰌌 {short}";
          tooltip-format = "{long}\nAlt+Shift to switch";
          on-click = "hyprctl switchxkblayout current next";
        };
      };
    };
}
