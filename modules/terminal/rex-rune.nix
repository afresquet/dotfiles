# Rex Rune, an unofficial native Linux client for Rex: it attaches to a Rex
# server (the local one the rex command starts, or another host over SSH or
# HTTPS) without starting or stopping it.
{ inputs, self, ... }:
{
  flake.modules.nixos.rex-rune.nix.settings = {
    extra-substituters = [ "https://rex-rune.cachix.org" ];
    extra-trusted-public-keys = [
      "rex-rune.cachix.org-1:a4YAUumUdnqntmKL5x1x7tg5v6JQ7Th2S8oBIZlO71E="
    ];
  };

  flake.modules.homeManager.rex-rune =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    {
      imports = [ self.modules.homeManager.rex ];

      options.rexRune.package = lib.mkOption {
        type = lib.types.package;
        default = inputs.rex-rune.packages.${pkgs.stdenv.hostPlatform.system}.default;
        readOnly = true;
        internal = true;
      };

      config.home.packages = [ config.rexRune.package ];
    };
}
