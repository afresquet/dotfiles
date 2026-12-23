{ inputs, ... }:
let
  inherit (inputs) aurora;
  inherit (aurora.inputs) apple-silicon;
in
{
  flake.modules.nixos.apple-silicon = { lib, ... }: {
    imports = [
      apple-silicon.nixosModules.default
      aurora.nixosModules.default
      aurora.nixosModules.image
      aurora.nixosModules.installed
    ];

    nixpkgs.overlays = [
      apple-silicon.overlays.default
      aurora.overlays.default
    ];
    nix.registry.nixpkgs.flake = lib.mkDefault aurora.inputs.nixpkgs;
  };
}
