{
  # Navidrome client.
  flake.modules.nixos.feishin =
    { pkgs, ... }:
    {
      environment.systemPackages = [ pkgs.feishin ];
    };
}
