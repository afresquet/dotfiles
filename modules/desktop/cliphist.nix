{ self, ... }:
{
  flake.modules.homeManager.cliphist =
    {
      lib,
      config,
      pkgs,
      ...
    }:
    let
      cliphist = lib.getExe config.services.cliphist.package;
      rofi = lib.getExe config.programs.rofi.package;

      # Rofi returns 10 for the custom Delete key. Capture the status before
      # errexit treats cancellation or deletion as a failure.
      picker = pkgs.writeShellApplication {
        name = "clipboard-history";
        text = ''
          while true; do
            rc=0
            pick=$(${cliphist} list | ${rofi} -dmenu -i -no-custom -no-show-icons \
              -display-columns 2 -p 󰅌 \
              -kb-delete-entry "" -kb-remove-char-forward "Control+d" \
              -kb-custom-1 "Delete") || rc=$?
            case $rc in
              0)
                if [ -n "$pick" ]; then
                  printf '%s\n' "$pick" | ${cliphist} decode | ${lib.getExe' pkgs.wl-clipboard "wl-copy"}
                fi
                exit 0
                ;;
              10)
                if [ -n "$pick" ]; then
                  printf '%s\n' "$pick" | ${cliphist} delete
                fi
                ;;
              *) exit 0 ;;
            esac
          done
        '';
      };
    in
    {
      imports = [ self.modules.homeManager.rofi ];

      options = {
        cliphist.picker = lib.mkOption {
          type = lib.types.package;
          default = picker;
          readOnly = true;
          internal = true;
        };
      };

      config = {
        services.cliphist.enable = true;
        home.packages = [ picker ];
      };
    };
}
