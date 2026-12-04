{
  flake.modules.homeManager.silicon =
    { pkgs, ... }:
    {
      home.packages = [ pkgs.silicon ];

      xdg.configFile."silicon/config".text = ''
        --no-window-controls
        --to-clipboard
      '';
    };
}
