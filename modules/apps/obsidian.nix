{ self, ... }:
{
  flake.modules.nixos.obsidian =
    { pkgs, ... }:
    {
      imports = [ self.modules.nixos.allowed-unfree ];

      environment.systemPackages = [ pkgs.obsidian ];

      allowedUnfree = [ "obsidian" ];
    };

  flake.modules.homeManager.obsidian = {
    imports = [ self.modules.homeManager.allowed-unfree ];

    programs.obsidian.enable = true;

    allowedUnfree = [ "obsidian" ];
  };
}
