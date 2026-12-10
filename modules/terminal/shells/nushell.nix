{ self, ... }:
{
  # Nushell is every machine's login shell, so whatever starts the user's
  # shell (a terminal, Rex restoring a pane and resuming a program in it, sshd)
  # gets it directly rather than through a bash or zsh that execs it.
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

  # nix-darwin only sets the login shell of users in `users.knownUsers`, and
  # removing one from that list deletes the account, so the shell is only made
  # a valid one here; switching to it is a one-time
  # `chsh -s /run/current-system/sw/bin/nu`.
  flake.modules.darwin.nushell =
    { pkgs, ... }:
    {
      environment = {
        systemPackages = [ pkgs.nushell ];
        shells = [ pkgs.nushell ];
      };
    };

  flake.modules.homeManager.nushell =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    {
      programs.nushell = {
        enable = true;

        settings.show_banner = false;
        loadSessionVariables = true;

        # On macOS only zsh and bash get Nix's PATH (nix-darwin's /etc/zshenv
        # and /etc/bashrc); a nushell login shell started from the bare launchd
        # PATH, such as a Rex pane, can't find home-manager's programs.
        extraEnv = lib.mkIf pkgs.stdenv.hostPlatform.isDarwin ''
          $env.PATH = $env.PATH | split row (char esep) | prepend [
            "${config.home.profileDirectory}/bin"
            "/run/current-system/sw/bin"
            "/nix/var/nix/profiles/default/bin"
          ] | uniq
        '';

        shellAliases = config.home.shellAliases;
      };
    };
}
