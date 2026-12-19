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
      # Append caches so individual aspects cannot replace cache.nixos.org.
      extra-substituters = [ "https://nix-community.cachix.org" ];
      extra-trusted-public-keys = [
        "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs="
      ];
    };
  };
}
