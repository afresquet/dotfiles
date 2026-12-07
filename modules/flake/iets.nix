# iets, the Rust Nix evaluator agents build the checks with locally
# (`nix run .#iets -- build .#checks`, see AGENTS.md): an input so its version
# moves with the weekly flake update instead of whatever master is that day.
# Every home installs the same package, which puts it in the closures CI builds
# and pushes to Cachix, so `nix run .#iets` downloads it instead of compiling
# it (a long Rust build, worst on the Pi).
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
