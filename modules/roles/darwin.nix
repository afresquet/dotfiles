{
  inputs,
  self,
  lib,
  config,
  ...
}:
let
  inherit (config) meta;
in
{
  flake.modules.darwin.base = {
    imports = [
      inputs.determinate.darwinModules.default
      self.modules.darwin.cachix
      self.modules.darwin.nushell
      self.modules.darwin.rex
      self.modules.darwin.sandbox
    ];

    nixpkgs.overlays = [
      self.overlays.additions
      self.overlays.modifications
    ];

    # Determinate manages the Nix installation and owns nix.conf; our settings
    # go to /etc/nix/nix.custom.conf through its module.
    determinateNix = {
      enable = true;
      # Set for everyone because the user is not a trusted Nix user (that is
      # root in all but name), so a flake's own `nixConfig` caches are
      # ignored. Without it the harvest project's devenv shell gets compiled
      # from source.
      customSettings = {
        extra-substituters = [ "https://devenv.cachix.org" ];
        extra-trusted-public-keys = [
          "devenv.cachix.org-1:w1cLUi8dv3hnoSPGAuibQv+f9TZLr6cv/Hm9XgU50cw="
        ];
      };
    };

    system.stateVersion = 5;
    system.primaryUser = lib.mkDefault meta.user.name;

    nixpkgs.hostPlatform = "aarch64-darwin";
  };
}
