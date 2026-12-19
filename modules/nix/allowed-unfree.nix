# Standalone Home Manager creates its own nixpkgs instance. Pass through
# the host's allowlist explicitly (nixpkgs#55674).
let
  allowedUnfree =
    { lib, config, ... }:
    {
      options = {
        allowedUnfree = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [ ];
        };

        nixosAllowedUnfree = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [ ];
          description = "Unfree packages allowed by the parent NixOS config; home-manager uses this to inherit from NixOS.";
        };
      };

      config = {
        nixpkgs.config.allowUnfreePredicate =
          p: builtins.elem (lib.getName p) (config.allowedUnfree ++ config.nixosAllowedUnfree);
      };
    };
in
{
  flake.modules.nixos.allowed-unfree = allowedUnfree;
  flake.modules.darwin.allowed-unfree = allowedUnfree;
  flake.modules.homeManager.allowed-unfree = allowedUnfree;
}
