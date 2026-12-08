{
  flake.modules.nixos.bluetooth =
    { pkgs, ... }:
    {
      hardware.bluetooth = {
        enable = true;
        powerOnBoot = true;
        settings.General = {
          JustWorksRepairing = "confirm";
          Experimental = true;
        };
      };

      environment.systemPackages = [ pkgs.bluetuith ];
    };
}
