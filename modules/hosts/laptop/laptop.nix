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
  flake.nixosConfigurations.Alvaro-Laptop = inputs.nixpkgs.lib.nixosSystem {
    modules = [
      (
        {
          config,
          lib,
          pkgs,
          ...
        }:
        {
          imports = with self.modules.nixos; [
            desktop
            openlogi
            inputs.nixos-hardware.nixosModules.framework-13-7040-amd
            inputs.disko.nixosModules.disko
            ./hardware-configuration.nix
          ];

          networking.hostName = "Alvaro-Laptop";
          users.users.${config.system.primaryUser}.openssh.authorizedKeys.keys = with keys; [
            afresquet
            alvaroDesktop
            alvarosMacMini
            alvaroPhone
            rexPhone
          ];

          disko.devices.disk.system = {
            type = "disk";
            device = "/dev/disk/by-id/nvme-Patriot_M.2_P300_256GB_P300MDCB260810007620_1";
            content = {
              type = "gpt";
              partitions = {
                ESP = {
                  priority = 1;
                  uuid = "e4baf373-3337-48ba-8609-56f75c56d2c3";
                  size = "512M";
                  type = "EF00";
                  content = {
                    type = "filesystem";
                    format = "vfat";
                    mountpoint = "/boot";
                  };
                };
                swap = {
                  priority = 2;
                  uuid = "b8abe1c7-d20b-4f9f-9700-aa577f900b34";
                  size = "34G";
                  type = "8200";
                  content.type = "swap";
                };
                root = {
                  priority = 3;
                  uuid = "87a4f371-13b7-4765-bc39-4acae5a8e074";
                  size = "100%";
                  content = {
                    type = "filesystem";
                    format = "ext4";
                    mountpoint = "/";
                  };
                };
              };
            };
          };

          # This laptop only supports s2idle. Hibernate on battery to limit standby
          # drain and use a fixed resume device so recovery doesn't depend on EFI variables.
          boot.resumeDevice = (lib.head config.swapDevices).device;
          services.logind.settings.Login = {
            HandleLidSwitch = "suspend-then-hibernate";
            HandleLidSwitchExternalPower = "suspend";
          };
          systemd.sleep.settings.Sleep.HibernateDelaySec = "1h";
          # A staged upgrade can change the default kernel. Resume with the kernel
          # that wrote the image, then clear the override if sleep ends early.
          environment.etc."systemd/system-sleep/boot-current-entry".source = lib.getExe (
            pkgs.writeShellApplication {
              name = "boot-current-entry";
              runtimeInputs = [ config.systemd.package ];
              text = ''
                case "$2" in
                  hibernate | suspend-then-hibernate | hybrid-sleep)
                    if [ "$1" = pre ]; then
                      bootctl set-oneshot @current
                    else
                      bootctl set-oneshot ""
                    fi
                    ;;
                esac
              '';
            }
          );

          # Fingerprint PAM blocks SDDM after password entry. The keyring also needs the password.
          security.pam.services.login.fprintAuth = false;
          # Hyprlock handles fingerprint natively alongside the password field, so
          # its PAM stack (defined in the desktop aspect) must stay password-only too.
          security.pam.services.hyprlock.fprintAuth = false;

          # SDDM's Weston compositor runs at 1x, so the greeter is tiny on this panel.
          # Match the scale Hyprland picks for eDP-1 ("auto").
          sddm.greeterEnvironment = [ "QT_SCALE_FACTOR=1.5" ];
        }
      )
    ];
  };

  flake.homeConfigurations."afresquet@Alvaro-Laptop" =
    inputs.home-manager.lib.homeManagerConfiguration
      {
        inherit (self.nixosConfigurations.Alvaro-Laptop) pkgs;
        modules = [
          {
            imports = with self.modules.homeManager; [
              framework-speakers
              linux-desktop
            ];

            nixosAllowedUnfree = self.nixosConfigurations.Alvaro-Laptop.config.allowedUnfree;
            autoUpgrade.configuration = "afresquet@Alvaro-Laptop";

            btop.rocmSupport = true;

            hyprlock.fingerprint = true;

            hyprland.monitors = [
              {
                name = "eDP-1";
                width = 2256;
                height = 1504;
                refreshRate = 59.93;
                x = 0;
                y = 0;
                scale = "auto";
                enable = true;
              }
            ];

            waybar = {
              laptop = true;
              statsIcon = "<span size='x-large'>󰌢</span>";
            };
          }
        ];
      };
}
