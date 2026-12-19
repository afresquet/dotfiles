{ self, ... }:
{
  flake.modules.homeManager.rpi-imager =
    { lib, pkgs, ... }:
    {
      home.packages = lib.mkIf pkgs.stdenv.hostPlatform.isLinux [ pkgs.rpi-imager ];
    };

  flake.modules.darwin.rpi-imager = {
    imports = [ self.modules.darwin.homebrew ];

    homebrew.casks = [ "raspberry-pi-imager" ];
  };
}
