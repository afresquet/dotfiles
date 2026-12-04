{ inputs, ... }:
{
  flake.modules.homeManager.zen-browser =
    {
      lib,
      config,
      pkgs,
      ...
    }:
    {
      imports = [ inputs.zen-browser.homeModules.beta ];

      programs.zen-browser = {
        enable = true;
        profiles.default = { };
      };

      stylix.targets.zen-browser.profileNames = [ "default" ];

      # Not `programs.zen-browser.setAsDefaultBrowser`: that goes through
      # xdg.mimeApps, which would make mimeapps.list a read-only link (and fail
      # activation over the existing file) and claims text/plain and JSON too.
      home.activation.defaultBrowser = lib.hm.dag.entryAfter [ "installPackages" "linkGeneration" ] ''
        run env -u BROWSER \
          PATH=${config.home.profileDirectory}/bin:$PATH \
          XDG_DATA_DIRS=${config.home.profileDirectory}/share \
          ${lib.getExe' pkgs.xdg-utils "xdg-settings"} set default-web-browser zen-beta.desktop
      '';
    };
}
