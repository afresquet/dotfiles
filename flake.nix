{
  description = "NixOS, nix-darwin and home-manager configurations for all my machines";

  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";
    systems.url = "github:nix-systems/default";
    microvm = {
      url = "github:microvm-nix/microvm.nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    nix-darwin = {
      url = "github:LnL7/nix-darwin";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    nixos-hardware = {
      url = "github:nixos/nixos-hardware/master";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Keep the Pi's stable nixpkgs pin to reuse its binary cache.
    nixos-raspberrypi.url = "github:nvmd/nixos-raspberrypi";
    # Keep the Mini's kernel, firmware and boot integration on the installed release.
    aurora.url = "github:aurora-silicon/nixos-aurora/199800e9fba9b277add7109f0f001e3568a2aaf1";
    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    zen-browser = {
      url = "github:0xc000022070/zen-browser-flake";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        home-manager.follows = "home-manager";
      };
    };
    # Deliberately not following nixpkgs so the hyprland.cachix.org binaries
    # match.
    hyprland.url = "github:hyprwm/Hyprland";
    stylix = {
      url = "github:nix-community/stylix";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        systems.follows = "systems";
      };
    };
    agenix = {
      url = "github:ryantm/agenix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    determinate = {
      url = "https://flakehub.com/f/DeterminateSystems/determinate/3";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    vpn-confinement.url = "github:Maroka-chan/VPN-Confinement";
    nixflix = {
      url = "github:kiriwalawren/nixflix";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        # The same path module as ours, so importing both evaluates it once.
        vpn-confinement.follows = "vpn-confinement";
      };
    };
    hunk = {
      url = "github:modem-dev/hunk";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        systems.follows = "systems";
      };
    };
    pods = {
      url = "github:superultrainc/pods";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Prebuilt release binaries; the channel URL locks to an immutable
    # per-release tarball.
    rex = {
      url = "https://pkgs.superlogical.com/rex/nix/stable.tar.gz";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Deliberately not following nixpkgs so the rex-rune.cachix.org binaries
    # match.
    rex-rune.url = "github:shuv1337/rex-rune";
    treefmt-nix = {
      url = "github:numtide/treefmt-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    flake-parts = {
      url = "github:hercules-ci/flake-parts";
      inputs.nixpkgs-lib.follows = "nixpkgs";
    };
    # Deliberately not following nixpkgs: its Rust toolchain pin is the one
    # its CI tests.
    iets.url = "github:numtide/iets";
    import-tree.url = "github:vic/import-tree";
  };

  # Generated hardware files are ordinary NixOS modules imported by their hosts.
  outputs =
    inputs:
    inputs.flake-parts.lib.mkFlake { inherit inputs; } (
      inputs.import-tree.matchNot ".*/hardware-configuration\\.nix" ./modules
    );
}
