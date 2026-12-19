{ self, inputs, ... }:
{
  flake.modules.nixos.pods = {
    imports = [ self.modules.nixos.bluetooth ];

    # BlueZ's advertisement monitor, through which pods reads the case battery
    # and ear state while the AirPods are away and auto connects them.
    hardware.bluetooth.settings.General.Experimental = true;

    # WirePlumber switches to the headset profile during recording. Pods can
    # use the microphone while keeping A2DP playback.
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
          # BlueZ sticks to the first registered player. Register only playerctld
          # so headset controls follow the active player.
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
