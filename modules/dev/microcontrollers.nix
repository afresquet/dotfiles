{ self, ... }:
{
  flake.modules.nixos.microcontrollers =
    { config, pkgs, ... }:
    let
      # Extract only the udev rules from the pinned source: platformio-core.udev
      # is an output of the full derivation, so using it still builds the Python toolchain.
      platformio-udev-rules = pkgs.runCommand "platformio-udev-rules" { } ''
        install -Dm444 \
          ${pkgs.platformio-core.src}/platformio/assets/system/99-platformio-udev.rules \
          "$out/lib/udev/rules.d/99-platformio-udev.rules"
      '';
    in
    {
      imports = [ self.modules.nixos.primary-user ];

      environment.systemPackages = with pkgs; [ arduino-ide ];

      users.users.${config.system.primaryUser}.extraGroups = [ "dialout" ];

      services.udev.packages = [
        platformio-udev-rules
        pkgs.openocd
      ];
    };
}
