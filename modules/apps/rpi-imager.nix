{ self, ... }:
{
  flake.modules.nixos.rpi-imager =
    { pkgs, ... }:
    {
      environment.systemPackages = [ pkgs.rpi-imager ];
    };

  flake.modules.darwin.rpi-imager = {
    imports = [ self.modules.darwin.homebrew ];

    homebrew.casks = [ "raspberry-pi-imager" ];
  };
}
