{ self, ... }:
{
  flake.modules.homeManager.discord =
    { pkgs, ... }:
    {
      imports = [ self.modules.homeManager.allowed-unfree ];

      # Not `programs.discord`: it always writes settings.json as a read-only
      # link, over the one Discord keeps its own state in.
      home.packages = [ pkgs.discord ];

      allowedUnfree = [
        "discord"
        "discord-unwrapped"
      ];
    };
}
