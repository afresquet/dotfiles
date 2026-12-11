{
  flake.modules.nixos.bluetooth.hardware.bluetooth = {
    enable = true;
    powerOnBoot = true;
    settings.General = {
      JustWorksRepairing = "confirm";
      Experimental = true;
    };
  };
}
