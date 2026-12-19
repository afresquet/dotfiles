# Include the pinned evaluator in home closures so CI caches it for the Pi.
{ inputs, lib, ... }:
{
  perSystem =
    { inputs', ... }:
    {
      apps.iets = {
        type = "app";
        program = lib.getExe inputs'.iets.packages.default;
        meta.description = "Nix evaluator for running the checks fast";
      };
    };

  flake.modules.homeManager.iets =
    { pkgs, ... }:
    {
      home.packages = [ inputs.iets.packages.${pkgs.stdenv.hostPlatform.system}.default ];
    };
}
