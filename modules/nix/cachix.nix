let
  substituter = "https://afresquet-dotfiles.cachix.org";
  key = "afresquet-dotfiles.cachix.org-1:14Rw96q4DN7l6kkvY3ducxkBwDQrQv8BlHg4XIxkC50=";
in
{
  flake.modules.nixos.cachix.nix.settings = {
    extra-substituters = [ substituter ];
    extra-trusted-public-keys = [ key ];
  };

  flake.modules.darwin.cachix.determinateNix.customSettings = {
    extra-substituters = [ substituter ];
    extra-trusted-public-keys = [ key ];
  };
}
