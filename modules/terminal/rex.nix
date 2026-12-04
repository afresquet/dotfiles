# Rex, Superlogical's multiplexer, reached only over SSH: the apps (Mac and
# iOS, Add Remote Host, ssh://user@host) run the rex command on the host, which
# starts a Rex server for the account they log in as. No system service, so
# nothing listens on the network. Every home gets the rex command, its
# terminfo and the ssh guard that keeps TERM=xterm-rex from reaching hosts
# without the entry; the Macs get the app.
{ inputs, self, ... }:
{
  # The flake has no nix-darwin module and only packages the CLI; the app is a
  # signed DMG, so it comes from the cask.
  flake.modules.darwin.rex = {
    homebrew = {
      enable = true;
      casks = [ "rex-app" ];
    };
  };

  flake.modules.homeManager.rex = {
    imports = [
      inputs.rex.homeManagerModules.default
      # The ssh guard is written to ~/.ssh/config, which home-manager only
      # manages with programs.ssh on.
      self.modules.homeManager.ssh
    ];

    programs.rex.enable = true;
  };
}
