# AirPods battery, listening modes and ear detection, with a tray icon of its
# own.
{ self, inputs, ... }:
{
  flake.modules.nixos.pods = {
    imports = [ self.modules.nixos.bluetooth ];

    # BlueZ's advertisement monitor, through which pods reads the case battery
    # and ear state while the AirPods are away and auto connects them.
    hardware.bluetooth.settings.General.Experimental = true;

    # pods' mic source records without leaving A2DP. WirePlumber's autoswitch
    # keeps a loopback source per headset (fed by bluez_capture_internal, so
    # Waybar's privacy module shows a mic in use whenever something reads it)
    # that drops the AirPods to the headset profile once an app records from
    # it.
    services.pipewire.wireplumber.extraConfig.pods."wireplumber.settings"."bluetooth.autoswitch-to-headset-profile" =
      false;
  };

  flake.modules.homeManager.pods =
    { pkgs, ... }:
    {
      imports = [ inputs.pods.homeManagerModules.default ];

      services = {
        pods.enable = true;
        # Registers the MPRIS players with BlueZ as AVRCP players. Without
        # one the AirPods never learn that anything plays and send Play for
        # every stem press, never Next or Previous.
        mpris-proxy = {
          enable = true;
          # BlueZ binds a connection to the first player registered and never
          # follows the one in use, so a press could go to an idle player
          # (and pause-other-players then paused the real one). Register only
          # playerctld, which proxies whichever player is active.
          package = pkgs.bluez.overrideAttrs (old: {
            postPatch = (old.postPatch or "") + ''
              substituteInPlace tools/mpris-proxy.c --replace-fail \
                '!g_str_has_prefix(name, "org.mpris")' \
                'g_strcmp0(name, "org.mpris.MediaPlayer2.playerctld")'
            '';
          });
        };
      };
    };
}
