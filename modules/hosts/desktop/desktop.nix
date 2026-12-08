# Alvaro-Desktop: the NixOS desktop and its home config.
{
  inputs,
  self,
  config,
  ...
}:
let
  inherit (config.meta) keys;
in
{
  flake.nixosConfigurations.Alvaro-Desktop = inputs.nixpkgs.lib.nixosSystem {
    modules = [
      (
        { config, ... }:
        {
          imports = with self.modules.nixos; [
            desktop
            sunshine
            quickemu
            openlogi
            ./hardware-configuration.nix
          ];

          networking.hostName = "Alvaro-Desktop";
          users.users.${config.system.primaryUser}.openssh.authorizedKeys.keys = with keys; [
            afresquet
            alvaroLaptop
            alvarosMacMini
            alvaroPhone
            rexPhone
          ];

          boot.initrd.kernelModules = [ "amdgpu" ];
          services.xserver.videoDrivers = [ "amdgpu" ];

          # Data SSD: don't drop into emergency mode if it's disconnected or fails.
          fileSystems."/mnt/ssd".options = [
            "noatime"
            "nofail"
          ];

          networking.interfaces.enp9s0.wakeOnLan.enable = true;

          security.polkit.extraConfig = ''
            polkit.addRule(function(action, subject) {
              if (
                subject.user == "${config.system.primaryUser}" &&
                (action.id == "org.freedesktop.login1.suspend" ||
                  action.id == "org.freedesktop.login1.suspend-multiple-sessions")
              ) {
                return polkit.Result.YES;
              }
            });
          '';
        }
      )
    ];
  };

  flake.homeConfigurations."afresquet@Alvaro-Desktop" =
    inputs.home-manager.lib.homeManagerConfiguration
      {
        inherit (self.nixosConfigurations.Alvaro-Desktop) pkgs;
        modules = [
          (
            { lib, config, ... }:
            {
              imports = with self.modules.homeManager; [
                linux-desktop
              ];

              nixosAllowedUnfree = self.nixosConfigurations.Alvaro-Desktop.config.allowedUnfree;
              autoUpgrade.configuration = "afresquet@Alvaro-Desktop";

              stylix.opacity.terminal = 0.85;

              btop.rocmSupport = true;

              hyprland.monitors = [
                {
                  name = "DP-1";
                  width = 1920;
                  height = 1080;
                  refreshRate = 60.0;
                  x = 0;
                  y = 0;
                  enable = true;
                }

                {
                  name = "DP-2";
                  width = 1920;
                  height = 1080;
                  refreshRate = 60.0;
                  x = 1920;
                  y = 0;
                  enable = true;
                }

                {
                  name = "HDMI-A-1";
                  width = 3840;
                  height = 2160;
                  refreshRate = 60.0;
                  x = 3840;
                  y = 0;
                  scale = 2;
                  enable = true;
                }
              ];

              hyprland.workspaces =
                let
                  onMonitor =
                    index: names:
                    lib.genAttrs names (_: {
                      extraRules.monitor = (builtins.elemAt config.hyprland.monitors index).name;
                    });
                in
                onMonitor 0 [
                  "browser"
                  "terminal"
                  "file-manager"
                  "obsidian"
                  "steam"
                  "bambu-studio"
                  "rex"
                ]
                // onMonitor 1 [
                  "discord"
                  "telegram"
                  "whatsapp"
                  "music"
                  "_1password"
                ];
            }
          )
        ];
      };
}
