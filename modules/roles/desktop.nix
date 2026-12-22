{
  inputs,
  self,
  config,
  ...
}:
let
  inherit (config) meta;
in
{
  flake.modules.nixos.desktop =
    { config, pkgs, ... }:
    {
      imports = with self.modules.nixos; [
        base
        piper
        steam
        vr
        xpadneo
        self.modules.nixos."1password"
        docker
        sandbox
        pods
        microcontrollers
        audio
        bootloader
        fonts
        fwupd
        keyring
        mounting
        mullvad
        printing
        sddm
        rex-rune
      ];

      autoUpgrade = {
        operation = "boot";
        notify = true;
      };

      programs.hyprland = {
        enable = true;
        package = inputs.hyprland.packages.${pkgs.stdenv.hostPlatform.system}.hyprland;
        # The portal from the same flake, so the two stay in sync.
        portalPackage =
          inputs.hyprland.packages.${pkgs.stdenv.hostPlatform.system}.xdg-desktop-portal-hyprland;
        xwayland.enable = true;
      };

      security.pam.services.hyprlock = { };

      # SDDM takes its keyboard layout from here. `enable` stays although the
      # session is Wayland: it is also what puts the X fonts in Steam's runtime
      # and xrandr, xset and the like on the system.
      services.xserver = {
        enable = true;
        xkb = {
          inherit (meta.keyboard) layout variant options;
        };
      };

      # logind ignores long presses by default. Allow a clean shutdown before the firmware cuts power.
      services.logind.settings.Login = {
        HandlePowerKey = "suspend";
        HandlePowerKeyLongPress = "poweroff";
      };

      users.users.${config.system.primaryUser} = {
        isNormalUser = true;
        inherit (meta.user) description;
        extraGroups = [
          "networkmanager"
          "wheel"
          "tty"
        ];
        # Throwaway first-boot password, so a fresh install can log in at SDDM
        # (nixos-install only sets root's). Applies only when the user is
        # created; change it with `passwd` right after.
        initialHashedPassword = "$y$j9T$E.5Stg4OxQyS.Klz0g3bp.$vo08PBNqEDw8zn7ykhHoUwLEL7CdLHE2PoKXfGgTx88";
      };

      system.stateVersion = "23.11";

      boot.kernelPackages = pkgs.linuxPackages_latest;

      # Electron/Chromium apps (Discord, Obsidian, VS Code, ...) run natively on
      # Wayland instead of through XWayland: nixpkgs' wrappers add the ozone flags
      # when this is set. A session variable so every login gets it via PAM.
      environment.sessionVariables.NIXOS_OZONE_WL = "1";

      nix.settings = {
        extra-substituters = [
          "https://hyprland.cachix.org"
          "https://devenv.cachix.org"
          "https://nixos-raspberrypi.cachix.org"
        ];
        extra-trusted-public-keys = [
          "hyprland.cachix.org-1:a7pgxzMz7+chwVL3/pzj6jIBMioiJM7ypFP8PwtkuGc="
          "devenv.cachix.org-1:w1cLUi8dv3hnoSPGAuibQv+f9TZLr6cv/Hm9XgU50cw="
          "nixos-raspberrypi.cachix.org-1:4iMO9LXa8BqhU+Rpg6LQKiGa2lsNh/j2oiYLNOQ5sPI="
        ];
      };
    };

  flake.modules.homeManager.desktop =
    { lib, pkgs, ... }:
    {
      imports = with self.modules.homeManager; [
        base
        alacritty
        kitty
        insomnia
        stylix
      ];

      # Real copies rather than symlinks so Spotlight indexes the apps.
      targets.darwin = lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
        copyApps.enable = true;
        linkApps.enable = false;
      };
    };

  flake.modules.homeManager.linux-desktop =
    { lib, config, ... }:
    {
      imports = with self.modules.homeManager; [
        desktop
        wl-clipboard
        foot
        anki
        calibre
        discord
        heroic
        minecraft
        obsidian
        rpi-imager
        slicers
        vlc
        feishin
        cliphist
        pause-other-players
        pods
        firefoxpwa
        ghostty
        obs-studio
        remmina
        rofi
        swaync
        swayosd
        tailscale
        telegram-desktop
        waybar
        wlogout
        zen-browser
        hyprland
        swaync-hyprland
        wlogout-hyprland
        waybar-hyprland
        auto-upgrade
      ];

      autoUpgrade.notify = true;

      taildrop = {
        openLinks = true;
        notify = true;
      };

      home.sessionVariables = {
        TERMINAL = lib.getExe config.programs.ghostty.package;
        BROWSER = lib.getExe config.programs.zen-browser.finalPackage;
      };
    };
}
