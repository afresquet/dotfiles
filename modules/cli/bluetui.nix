{
  # Bluetooth TUI; Waybar's Bluetooth module opens it too.
  flake.modules.homeManager.bluetui =
    { pkgs, ... }:
    {
      home.packages = [ pkgs.bluetui ];
    };
}
