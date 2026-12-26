{
  flake.modules.homeManager.rpi-imager =
    { pkgs, ... }:
    {
      home.packages = [ pkgs.rpi-imager ];
    };
}
