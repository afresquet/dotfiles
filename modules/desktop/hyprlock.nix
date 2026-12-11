{ self, ... }:
{
  flake.modules.homeManager.hyprlock =
    { lib, config, ... }:
    let
      cfg = config.hyprlock;
    in
    {
      imports = [ self.modules.homeManager.stylix ];

      options.hyprlock = {
        # Requires fprintd on the system and `security.pam.services.hyprlock`
        # without fprintAuth, so password and fingerprint run in parallel.
        fingerprint = lib.mkEnableOption "fingerprint unlock";
      };

      config = {
        programs.hyprlock = {
          enable = true;
          settings = {
            general.hide_cursor = true;
            # The fade-in crossfades from a screencopy of the desktop: locking
            # waits for the capture, and when suspend interrupts the fade,
            # resume shows the translucent desktop until it finishes.
            animations.enabled = false;
            # A failed fingerprint shows only as the input field's fail text,
            # which fade_on_empty hides while no password has been typed.
            input-field.fade_on_empty = false;
            auth.fingerprint = lib.mkIf cfg.fingerprint {
              enabled = true;
              ready_message = "Scan fingerprint to unlock";
              present_message = "Scanning...";
            };
            # The fingerprint prompts (ready, scanning, retry) render only in a label.
            label = lib.mkIf cfg.fingerprint [
              {
                text = "$FPRINTPROMPT";
                font_family = config.stylix.fonts.sansSerif.name;
                font_size = 14;
                color = "rgb(${config.lib.stylix.colors.base05})";
                position = "0, -80";
                halign = "center";
                valign = "center";
              }
            ];
          };
        };

        services.hypridle = {
          enable = true;
          settings.general = {
            lock_cmd = "pidof hyprlock || hyprlock";
            # Lock before suspend (lid close, wlogout) and wait until the lock
            # screen is up so the desktop never flashes on resume.
            before_sleep_cmd = "loginctl lock-session";
            inhibit_sleep = 3;
          };
        };
      };
    };
}
