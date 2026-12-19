{ inputs, self, ... }:
{
  flake.modules.nixos.rex =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      rex = inputs.rex.packages.${pkgs.stdenv.hostPlatform.system}.rex;
    in
    {
      imports = [ self.modules.nixos.primary-user ];

      # Starts the user manager, and with it the home's Rex server, at boot
      # rather than at the first login, and keeps it after the last logout.
      users.users.${config.system.primaryUser}.linger = true;

      # Tailscale SSH gives NixOS logins a fixed PATH without ~/.nix-profile/bin,
      # where the home-manager rex lives, so the apps' `rex __internal
      # dial-stdio` failed with nu::shell::external_command.
      environment.systemPackages = [ rex ];

      # Rex probes Nushell with /bin/echo before restoring programs. NixOS lacks
      # that path. Remove the workaround once Rex looks up echo on PATH.
      systemd.tmpfiles.rules = [ "L+ /bin/echo - - - - ${lib.getExe' pkgs.coreutils "echo"}" ];

      assertions = [
        {
          assertion = rex.version == "1.0.1";
          message = "rex: now ${rex.version}; check whether its nushell probe still execs a hardcoded /bin/echo (strace -f -e trace=execve a `rex server run` that restores a session with a resumable program, and look for `rex-nu-probe`). If not, drop the /bin/echo link in modules/terminal/rex.nix; otherwise bump this version";
        }
      ];
    };

  flake.modules.darwin.rex = {
    imports = [ self.modules.darwin.homebrew ];

    homebrew.casks = [ "rex-app" ];
  };

  flake.modules.homeManager.rex =
    { pkgs, ... }:
    {
      imports = [
        inputs.rex.homeManagerModules.default
        # The ssh guard is written to ~/.ssh/config, which home-manager only
        # manages with programs.ssh on.
        self.modules.homeManager.ssh
      ];

      programs.rex = {
        enable = true;

        # Rex needs separate rules for bare commands because rex.match.any
        # requires at least one argument.
        config = ''
          rex.set("resume.trust.hx", { command = { "hx", rex.match.any }, detect = true })
          rex.set("resume.trust.hx-bare", { command = { "hx" }, detect = true })
          rex.set("resume.trust.lazygit", { command = { "lazygit", rex.match.any }, detect = true })
          rex.set("resume.trust.lazygit-bare", { command = { "lazygit" }, detect = true })
          rex.set("resume.trust.hunk", { command = { "hunk", rex.match.any }, detect = true })
          rex.set("resume.trust.hunk-bare", { command = { "hunk" }, detect = true })
        '';
      };

      # Without it the first rex command starts a server that exits once its
      # last session closes, so nothing is running after a reboot. Lingering
      # (nixos.rex) starts it at boot. The Macs' app runs the server itself.
      services.rex.enable = pkgs.stdenv.hostPlatform.isLinux;
    };
}
