{ self, ... }:
{
  flake.modules.nixos.microcontrollers =
    { config, pkgs, ... }:
    {
      imports = [ self.modules.nixos.primary-user ];

      environment.systemPackages = with pkgs; [ arduino-ide ];

      users.users.${config.system.primaryUser}.extraGroups = [ "dialout" ];

      services.udev.packages = with pkgs; [
        platformio-core
        openocd
      ];
    };
}
