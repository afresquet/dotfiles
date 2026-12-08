{ inputs, self, ... }:
{
  flake.modules.homeManager.zen-browser =
    {
      lib,
      config,
      pkgs,
      ...
    }:
    {
      imports = [
        inputs.zen-browser.homeModules.beta
        self.modules.homeManager.stylix
      ];

      programs.zen-browser = {
        enable = true;
        profiles.default = { };
      };

      stylix.targets.zen-browser.profileNames = [ "default" ];

      # Not `programs.zen-browser.setAsDefaultBrowser`: that goes through
      # xdg.mimeApps, which would make mimeapps.list a read-only link (and fail
      # activation over the existing file) and claims text/plain and JSON too.
      # `xdg-mime` (unlike `xdg-settings`) works without XDG_CURRENT_DESKTOP,
      # so activation succeeds over SSH and from the auto-upgrade timer.
      home.activation.defaultBrowser = lib.hm.dag.entryAfter [ "installPackages" "linkGeneration" ] ''
        run env -u BROWSER \
          PATH="${config.home.profileDirectory}/bin:$PATH" \
          XDG_DATA_DIRS="${config.home.profileDirectory}/share''${XDG_DATA_DIRS:+:$XDG_DATA_DIRS}" \
          ${lib.getExe' pkgs.xdg-utils "xdg-mime"} default zen-beta.desktop \
            x-scheme-handler/http x-scheme-handler/https text/html
      '';
    };
}
