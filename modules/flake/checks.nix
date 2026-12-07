# `nix flake check` evaluates nixosConfigurations itself but skips
# darwinConfigurations and homeConfigurations, which are not standard
# outputs. One check per configuration forces its derivation path: building
# a check only writes that path to a file, never the configuration, so every
# host (the Macs included) is evaluated from any system without a build.
{ lib, self, ... }:
let
  attrs = {
    nixos = c: c.config.system.build.toplevel;
    darwin = c: c.config.system.build.toplevel;
    home = c: c.activationPackage;
  };
in
{
  perSystem =
    { pkgs, ... }:
    {
      checks = lib.concatMapAttrs (
        kind: drv:
        lib.mapAttrs' (
          name: c:
          # No `@` or `.` in the check's name: `iets build .#checks` (used
          # locally for speed) walks the set as nix-build does, which silently
          # skips names outside [A-Za-z_][A-Za-z0-9-_+]*.
          lib.nameValuePair (lib.replaceStrings [ "@" "." ] [ "-" "-" ] "eval-${kind}-${name}") (
            pkgs.writeText (lib.strings.sanitizeDerivationName "eval-${kind}-${name}") (
              # The path, not a dependency: the check never builds the configuration.
              builtins.unsafeDiscardStringContext (drv c).drvPath
            )
          )
        ) self."${kind}Configurations"
      ) attrs;
    };
}
