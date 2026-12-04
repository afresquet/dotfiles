{ self, ... }:
{
  flake.modules.darwin.brave = {
    imports = [ self.modules.darwin.homebrew ];

    homebrew.casks = [ "brave-browser" ];
  };
}
