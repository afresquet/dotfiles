# Nix's own settings on every NixOS host. The Macs' Nix is Determinate's
# (roles/darwin.nix), which turns flakes on itself.
{
  flake.modules.nixos.nix-settings.nix = {
    # Hardlink identical store files from a daily timer rather than
    # auto-optimise-store, which hashes every file as it is written and slows
    # each upgrade.
    optimise.automatic = true;
    settings = {
      experimental-features = [
        "nix-command"
        "flakes"
      ];
      # `extra-` so each aspect and host adds its caches (cachix, rex-rune, the
      # desktops' Hyprland) to cache.nixos.org instead of replacing the list.
      extra-substituters = [ "https://nix-community.cachix.org" ];
      extra-trusted-public-keys = [
        "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs="
      ];
    };
  };
}
