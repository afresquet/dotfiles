# Alvaro-Laptop: the NixOS Framework laptop and its home config.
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
            ./hardware-configuration.nix
          ];

          networking.hostName = "Alvaro-Laptop";
          users.users.${config.system.primaryUser}.openssh.authorizedKeys.keys = with keys; [
            afresquet
            alvaroDesktop
            alvarosMacMini
            alvaroPhone
            rexPhone
            heeler
          ];

          services.libinput.touchpad.disableWhileTyping = true;

          # The 7040 firmware has no S3 ("deep"), only s2idle, which reaches
          # hardware sleep fine but still drains the battery over a night or a
          # weekend in a bag. On battery, closing the lid suspends and
          # hibernates to swap (larger than RAM) after an hour; on AC it only
          # suspends. The swap is named so the initrd resumes from it without
          # relying on the HibernateLocation EFI variable.
          boot.resumeDevice = "/dev/disk/by-uuid/f4255621-4c0b-46d2-9c61-137acab7266b";
          services.logind.settings.Login = {
            HandleLidSwitch = "suspend-then-hibernate";
            HandleLidSwitchExternalPower = "suspend";
          };
          systemd.sleep.settings.Sleep.HibernateDelaySec = "1h";
          # An image only resumes under the kernel that wrote it, but auto-upgrade
          # (operation "boot") and `nh os boot` make a newer generation, often with
          # a newer kernel, the default entry while the old one keeps running.
          # Waking from hibernation then booted that entry, failed to resume and
          # started fresh. Boot the running entry once after hibernating, and
          # drop the one-shot again if the machine wakes before it hibernates.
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

          # fprintd is enabled by nixos-hardware. SDDM authenticates through the
          # `login` stack, where pam_fprintd runs before pam_unix and blocks on the
          # sensor after a password is typed. Keep login password-only (the password
          # is also what unlocks gnome-keyring).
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
