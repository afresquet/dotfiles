{ lib, self, ... }:
let
  # Nix merges URLs and keys independently. Restrict both to public providers
  # before exporting anything to a runner, including the Cachix upload probes.
  public =
    value:
    builtins.match "https://([a-zA-Z0-9-]+[.]cachix[.]org|cache[.]nixos[.]org|pkgs[.]aurorasilicon[.]org/nixos-aurora/cache)" value
    != null;
  publicKey =
    value:
    builtins.match "([a-zA-Z0-9-]+[.]cachix[.]org-1|cache[.]nixos[.]org-1|aurora-nixos-1):[a-zA-Z0-9+/]+=*" value
    != null;
  settings =
    lib.mapAttrs (_: c: c.config.nix.settings) self.nixosConfigurations
    // lib.mapAttrs (_: c: c.config.determinateNix.customSettings) self.darwinConfigurations;
  hosts = lib.mapAttrs (
    _: s:
    lib.unique (
      builtins.filter public (
        map (lib.removeSuffix "/") (
          (s.substituters or [ "https://cache.nixos.org" ]) ++ (s.extra-substituters or [ ])
        )
      )
    )
  ) settings;
  keys = lib.unique (
    builtins.filter publicKey (
      lib.concatMap (s: (s.trusted-public-keys or [ ]) ++ (s.extra-trusted-public-keys or [ ])) (
        builtins.attrValues settings
      )
    )
  );
  urls = lib.unique (lib.concatLists (builtins.attrValues hosts));
in
{
  flake.lib.ciCaches = {
    inherit hosts;
    config = ''
      extra-substituters = ${lib.concatStringsSep " " urls}
      extra-trusted-public-keys = ${lib.concatStringsSep " " keys}
    '';
  };
}
