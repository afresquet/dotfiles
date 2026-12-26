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
            inputs.disko.nixosModules.disko
            ./hardware-configuration.nix
          ];

          networking = {
            hostName = "Alvaro-Desktop";
            interfaces.enp9s0.wakeOnLan.enable = true;
          };
          users.users.${config.system.primaryUser}.openssh.authorizedKeys.keys = with keys; [
            afresquet
            alvaroLaptop
            alvarosMacMini
            alvaroPhone
            rexPhone
          ];

          boot.initrd.kernelModules = [ "amdgpu" ];
          services.xserver.videoDrivers = [ "amdgpu" ];

          # Match the installed GPT, including the unaligned start of swap.
          disko.devices = {
            disk.system = {
              type = "disk";
              device = "/dev/disk/by-id/ata-Samsung_SSD_860_EVO_250GB_S4CJNF0N102688L";
              content = {
                type = "gpt";
                partitions = {
                  ESP = {
                    priority = 1;
                    uuid = "2c70a204-5bbf-4140-9a2e-8316e622ae19";
                    start = "4096";
                    size = "512M";
                    type = "EF00";
                    content = {
                      type = "filesystem";
                      format = "vfat";
                      mountpoint = "/boot";
                    };
                  };
                  root = {
                    priority = 2;
                    uuid = "ef716a07-109c-4525-9984-555281445a05";
                    type = "0700";
                    alignment = 1;
                    start = "1052672";
                    end = "469937126";
                    content = {
                      type = "filesystem";
                      format = "ext4";
                      mountpoint = "/";
                    };
                  };
                  swap = {
                    priority = 3;
                    uuid = "1fc1cda5-5d4d-41aa-8035-99f90cc1fdda";
                    type = "8200";
                    alignment = 1;
                    start = "469937127";
                    size = "18454938";
                    content.type = "swap";
                  };
                };
              };
            };

            # Mount the existing data partition without giving Disko a wipe or format step for it.
            nodev = {
              "/mnt/ssd" = {
                device = "/dev/disk/by-uuid/efc34edf-9cd3-4111-8718-7435539db25f";
                fsType = "ext4";
                mountOptions = [ "noatime" ];
              };
              "/home" = {
                device = "/mnt/ssd/home";
                fsType = "none";
                mountOptions = [ "bind" ];
              };
            };
          };
          fileSystems."/home".depends = [ "/mnt/ssd" ];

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
