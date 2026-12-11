{
  # Navidrome client.
  flake.modules.homeManager.feishin =
    { pkgs, ... }:
    {
      home.packages = [ pkgs.feishin ];
    };
}
