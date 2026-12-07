# iets, the Rust Nix evaluator agents build the checks with locally
# (`nix run .#iets -- build .#checks`, see AGENTS.md): an input so its version
# moves with the weekly flake update instead of whatever master is that day.
{ lib, ... }:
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
}
