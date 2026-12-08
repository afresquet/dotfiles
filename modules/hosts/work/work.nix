# mac-afresquet: the work MacBook (nix-darwin) and its home config. The
# system config is just Determinate Nix; no auto-upgrade, it is updated by
# hand.
{ inputs, self, ... }:
{
  flake.darwinConfigurations.mac-afresquet = inputs.nix-darwin.lib.darwinSystem {
    modules = [
      {
        imports = [ self.modules.darwin.base ];

        networking.hostName = "mac-afresquet";
        system.primaryUser = "alvaro.fresquet";

        determinateNix.customSettings = {
          cores = 2;
          max-jobs = 4;
        };
      }
    ];
  };

  flake.homeConfigurations."alvaro.fresquet@mac-afresquet" =
    inputs.home-manager.lib.homeManagerConfiguration
      {
        pkgs = import inputs.nixpkgs {
          system = "aarch64-darwin";
          overlays = [
            self.overlays.additions
            self.overlays.modifications
          ];
        };
        modules = [
          (
            { pkgs, ... }:
            {
              imports = with self.modules.homeManager; [
                desktop
              ];

              home.username = self.darwinConfigurations.mac-afresquet.config.system.primaryUser;

              stylix.opacity.terminal = 0.95;

              home.packages = with pkgs; [
                ruby
                cocoapods
              ];
            }
          )
        ];
      };
}
