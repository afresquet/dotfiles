{ config, ... }:
let
  inherit (config.meta) keyboard;
in
{
  flake.modules.nixos.locale = {
    time.timeZone = "Europe/Madrid";

    i18n.defaultLocale = "en_US.UTF-8";

    # SDDM takes its keyboard layout from here. `enable` stays although the
    # session is Wayland: it is also what puts the X fonts in Steam's runtime
    # and xrandr, xset and the like on the system.
    services.xserver = {
      enable = true;
      xkb = {
        inherit (keyboard) layout variant options;
      };
    };
  };
}
