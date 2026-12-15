{ self, config, ... }:
let
  inherit (config.meta) tailnet;
  userOf = c: c.config.system.primaryUser;
in
{
  flake.modules.nixos.ssh = _: {
    services.openssh = {
      enable = true;
      # Keys only: keyboard-interactive would otherwise still offer a PAM
      # password prompt with PasswordAuthentication off.
      settings = {
        PasswordAuthentication = false;
        KbdInteractiveAuthentication = false;
        PermitRootLogin = "no";
      };
    };
  };

  flake.modules.darwin.ssh =
    { config, ... }:
    {
      services.openssh = {
        enable = true;
        # Match NixOS: keys only, no password/PAM fallback or root login.
        # PATH: sshd hands sessions macOS's bare /usr/bin:/bin:/usr/sbin:/sbin,
        # and the nushell login shell runs `ssh host cmd` as `nu -c`, which
        # reads no config, so Nix's paths (which zsh got from nix-darwin's
        # /etc/zshenv) are missing and the Rex apps' `rex __internal
        # dial-stdio` isn't found.
        extraConfig = ''
          PasswordAuthentication no
          KbdInteractiveAuthentication no
          PermitRootLogin no
          SetEnv PATH=/Users/${config.system.primaryUser}/.nix-profile/bin:/run/current-system/sw/bin:/nix/var/nix/profiles/default/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin
        '';
      };
    };

  flake.modules.homeManager.ssh = _: {
    programs.ssh = {
      enable = true;
      enableDefaultConfig = false;

      settings = {
        "pi home-server" = {
          # Full name: the short one resolves to 127.0.0.2 through Pi-hole
          # where the tailnet search domain isn't applied (the Mac mini).
          HostName = "home-server.${tailnet}";
          User = userOf self.nixosConfigurations.Home-Server;
        };
        "mac mac-mini" = {
          HostName = "alvaros-mac-mini";
          User = userOf self.darwinConfigurations.Alvaros-Mac-mini;
        };
        desktop = {
          HostName = "alvaro-desktop";
          User = userOf self.nixosConfigurations.Alvaro-Desktop;
        };
        laptop = {
          HostName = "alvaro-laptop";
          User = userOf self.nixosConfigurations.Alvaro-Laptop;
        };
        "dad dad-server" = {
          HostName = "dad-server";
          User = userOf self.nixosConfigurations.Dad-Server;
        };
      };
    };
  };
}
