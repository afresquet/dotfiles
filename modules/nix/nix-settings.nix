# Nix's own settings on every NixOS host. The Macs' Nix is Determinate's
# (roles/darwin.nix), which turns flakes on itself.
{
  flake.modules.nixos.nix-settings.nix.settings = {
    auto-optimise-store = true;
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
}
