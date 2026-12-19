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

      # Keep mimeapps.list writable and avoid claiming text and JSON files.
      # xdg-mime also works during headless activation.
      home.activation.defaultBrowser = lib.hm.dag.entryAfter [ "installPackages" "linkGeneration" ] ''
        run env -u BROWSER \
          PATH="${config.home.profileDirectory}/bin:$PATH" \
          XDG_DATA_DIRS="${config.home.profileDirectory}/share''${XDG_DATA_DIRS:+:$XDG_DATA_DIRS}" \
          ${lib.getExe' pkgs.xdg-utils "xdg-mime"} default zen-beta.desktop \
            x-scheme-handler/http x-scheme-handler/https text/html
      '';
    };
}
