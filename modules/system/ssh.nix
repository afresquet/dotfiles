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
          User = userOf self.nixosConfigurations.Alvaros-Mac-mini;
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
