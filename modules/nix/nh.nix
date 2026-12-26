{ config, ... }:
let
  inherit (config.meta) repo;
in
{
  flake.modules.nixos.nh.programs.nh = {
    enable = true;
    flake = repo;
    clean = {
      enable = true;
      extraArgs = "--keep-since 4d --keep 3 --no-gcroots";
    };
  };

  flake.modules.homeManager.nh =
    {
      lib,
      config,
      ...
    }:
    {
      programs.nh.enable = true;

      home.shellAliases =
        let
          nh = lib.getExe config.programs.nh.package;
          local = "${config.home.homeDirectory}/dotfiles";
        in
        {
          # nix caches the GitHub tarball; --refresh makes it fetch the latest commit.
          noss = "${nh} os switch ${repo} -- --refresh";
          nost = "${nh} os test ${repo} -- --refresh";
          nosb = "${nh} os boot ${repo} -- --refresh";
          nhms = "${nh} home switch ${repo} -- --refresh";
          nossl = "${nh} os switch ${local}";
          nostl = "${nh} os test ${local}";
          nosbl = "${nh} os boot ${local}";
          nhmsl = "${nh} home switch ${local}";
          nca = "${nh} clean all --no-gcroots";
        };
    };
}
