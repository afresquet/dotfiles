{ self, ... }:
{
  flake.modules.homeManager.slicers =
    {
      lib,
      config,
      pkgs,
      ...
    }:
    {
      imports = [ self.modules.homeManager.allowed-unfree ];

      home.packages = with pkgs; [
        bambu-studio
        orca-slicer
        prusa-slicer
      ];

      # MakerWorld's "open in Bambu Studio" links. Through xdg-mime rather
      # than xdg.mimeApps, which would make mimeapps.list a read-only link
      # (see zen-browser).
      home.activation.bambuStudioLinks = lib.hm.dag.entryAfter [ "installPackages" "linkGeneration" ] ''
        run env \
          XDG_DATA_DIRS="${config.home.profileDirectory}/share''${XDG_DATA_DIRS:+:$XDG_DATA_DIRS}" \
          ${lib.getExe' pkgs.xdg-utils "xdg-mime"} default BambuStudio.desktop x-scheme-handler/bambustudio
      '';

      allowedUnfree = [ "bambu-studio" ];
    };
}
