{
  inputs,
  lib,
  moduleLocation,
  ...
}:
let
  inherit (lib) mkOption types;

  # The pinned flake-parts module leaves keys unset. Stable keys prevent
  # multiple imports of an aspect from duplicating its definitions.
  publish =
    class: name: module:
    { ... }:
    {
      key = "flake.modules.${class}.${name}";
      _class = class;
      _file = "${toString moduleLocation}#modules.${class}.${name}";
      imports = [ module ];
    };
in
{
  imports = [ inputs.home-manager.flakeModules.home-manager ];

  options.flake = {
    lib = mkOption { type = types.lazyAttrsOf types.raw; };

    modules = mkOption {
      type = types.lazyAttrsOf (types.lazyAttrsOf types.deferredModule);
      default = { };
      apply = lib.mapAttrs (class: lib.mapAttrs (publish class));
      description = ''
        Aspects by module class (`nixos`, `homeManager`) and name.
        Host files and other aspects import them as
        `self.modules.<class>.<name>`.
      '';
    };
  };

  config.systems = builtins.filter (lib.hasSuffix "-linux") (import inputs.systems);
}
