{ self, ... }:
{
  flake.modules.homeManager.obsidian = {
    imports = [ self.modules.homeManager.allowed-unfree ];

    programs.obsidian.enable = true;

    allowedUnfree = [ "obsidian" ];
  };
}
