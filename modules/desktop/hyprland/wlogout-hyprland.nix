{ self, ... }:
{
  # Hyprland tells the power menu the focused monitor's size, so it centers
  # there.
  flake.modules.homeManager.wlogout-hyprland =
    {
      lib,
      config,
      pkgs,
      ...
    }:
    {
      imports = with self.modules.homeManager; [
        wlogout
        hyprland
      ];

      wlogout.focusedOutputSize = lib.removeSuffix "\n" ''
        ${lib.getExe' config.wayland.windowManager.hyprland.finalPackage "hyprctl"} monitors -j |
          ${lib.getExe pkgs.jq} -r '.[] | select(.focused) | (if (.transform % 2) == 1 then [.height, .width] else [.width, .height] end) as [$w, $h] | "\(($w / .scale) | floor) \(($h / .scale) | floor)"'
      '';
    };
}
