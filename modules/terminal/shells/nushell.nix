{ self, ... }:
{
  flake.modules.nixos.nushell =
    { config, pkgs, ... }:
    let
      user = config.users.users.${config.system.primaryUser};
    in
    {
      imports = [ self.modules.nixos.primary-user ];

      users.users.${config.system.primaryUser}.shell = pkgs.nushell;

      # NixOS doesn't list a user's shell in /etc/shells by itself.
      environment.shells = [ user.shell ];
    };

  flake.modules.homeManager.nushell = { config, ... }: {
    programs.nushell = {
      enable = true;

      settings.show_banner = false;
      loadSessionVariables = true;

      shellAliases = config.home.shellAliases;
    };
  };
}
