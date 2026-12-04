{ self, ... }:
{
  # Xbox controllers over Bluetooth.
  flake.modules.nixos.xpadneo = {
    imports = [ self.modules.nixos.bluetooth ];

    hardware.xpadneo.enable = true;
  };
}
