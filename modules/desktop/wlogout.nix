{ self, ... }:
{
  flake.modules.homeManager.wlogout =
    {
      lib,
      config,
      pkgs,
      ...
    }:
    let
      c = config.lib.stylix.colors.withHashtag;
      wlogout = config.programs.wlogout.package;
      icons = "${wlogout}/share/wlogout/icons";

      # wlogout sizes buttons from pixel margins, so when the compositor can
      # tell the focused monitor's size, center two rows of three 200px
      # squares (20px apart) on it; otherwise keep wlogout's default margins.
      # The CSS keeps each button exactly that size: no padding, border
      # counted in.
      args = "-b 3 -c 20 -r 20";
      size = config.wlogout.focusedOutputSize;
      launcher = pkgs.writeShellApplication {
        name = "power-menu";
        text =
          if size == null then
            ''
              exec ${lib.getExe wlogout} ${args} -n "$@"
            ''
          else
            ''
              read -r w h < <(${size})
              x=$(( (w - (3 * 200 + 2 * 20)) / 2 ))
              y=$(( (h - (2 * 200 + 20)) / 2 ))
              x=$(( x < 0 ? 0 : x ))
              y=$(( y < 0 ? 0 : y ))
              exec ${lib.getExe wlogout} ${args} -L "$x" -R "$x" -T "$y" -B "$y" -n "$@"
            '';
      };
    in
    {
      imports = [ self.modules.homeManager.stylix ];

      options.wlogout = {
        launcher = lib.mkOption {
          type = lib.types.package;
          default = launcher;
          readOnly = true;
          internal = true;
        };
        focusedOutputSize = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
          internal = true;
          description = "Shell command printing the focused output's logical width and height, for centering the menu; set by the compositor's integration (wlogout-hyprland).";
        };
      };

      config = {
        home.packages = [ launcher ];

        programs.wlogout = {
          enable = true;
          layout = [
            {
              label = "lock";
              action = "loginctl lock-session";
              text = "Lock";
              keybind = "l";
            }
            {
              label = "hibernate";
              action = "systemctl hibernate";
              text = "Hibernate";
              keybind = "h";
            }
            {
              label = "logout";
              # End only the graphical session, leaving lingering services (Rex) alive.
              action = ''loginctl terminate-session "$XDG_SESSION_ID"'';
              text = "Logout";
              keybind = "e";
            }
            {
              label = "suspend";
              action = "systemctl suspend";
              text = "Suspend";
              keybind = "u";
            }
            {
              label = "reboot";
              action = "systemctl reboot";
              text = "Reboot";
              keybind = "r";
            }
            {
              label = "shutdown";
              action = "systemctl poweroff";
              text = "Shutdown";
              keybind = "s";
            }
          ];

          # Matches rofi and swaync: dark blurred backdrop, base01 cards with
          # 16px corners, blue accent on focus. Shut down is red on focus.
          style = ''
            * {
              background-image: none;
              box-shadow: none;
              font-family: "${config.stylix.fonts.monospace.name}";
              font-size: 16px;
            }

            window {
              background-color: alpha(${c.base00}, 0.6);
            }

            button {
              color: ${c.base04};
              min-width: 196px;
              min-height: 196px;
              padding: 0;
              background-color: alpha(${c.base01}, 0.92);
              border: 2px solid ${c.base02};
              border-radius: 16px;
              background-repeat: no-repeat;
              background-position: center 38%;
              background-size: 34%;
              outline-style: none;
            }

            button:focus,
            button:hover {
              background-color: ${c.base02};
              border-color: ${c.base0D};
              color: ${c.base05};
            }

            #shutdown:focus,
            #shutdown:hover {
              border-color: ${c.base08};
            }

            #lock { background-image: image(url("${icons}/lock.png")); }
            #hibernate { background-image: image(url("${icons}/hibernate.png")); }
            #logout { background-image: image(url("${icons}/logout.png")); }
            #suspend { background-image: image(url("${icons}/suspend.png")); }
            #reboot { background-image: image(url("${icons}/reboot.png")); }
            #shutdown { background-image: image(url("${icons}/shutdown.png")); }
          '';
        };
      };
    };
}
