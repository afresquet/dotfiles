{
  flake.modules.homeManager.hyprland =
    {
      lib,
      config,
      pkgs,
      ...
    }:
    let
      cfg = config.hyprland;
      inherit (lib.generators) mkLuaInline;

      menuBar = lib.getExe pkgs.waybar;

      browser = lib.getExe config.programs.zen-browser.finalPackage;
      webApp =
        name:
        let
          inherit (config.programs.firefoxpwa) package profiles;
          sites = lib.concatMapAttrs (_: profile: profile.sites) profiles;
          ulid = lib.findFirst (ulid: sites.${ulid}.name == name) (throw "no firefoxpwa site named ${name}") (
            builtins.attrNames sites
          );
        in
        "${lib.getExe package} site launch ${ulid}";
      fileManager = lib.getExe pkgs.nautilus;
      terminal = lib.getExe config.programs.ghostty.package;
      discord = lib.getExe pkgs.discord;
      steam = lib.getExe pkgs.steam;
      obsidian = lib.getExe pkgs.obsidian;
      telegram = lib.getExe pkgs.telegram-desktop;
      whatsapp = webApp "WhatsApp";
      _1password = lib.getExe pkgs._1password-gui;
      twitter = webApp "X";
      music = lib.getExe pkgs.feishin;
      bambu-studio = lib.getExe pkgs.bambu-studio;
      rex = lib.getExe config.rexRune.package;

      rofi = lib.getExe config.programs.rofi.package;
      launcher = "${rofi} -show drun";
      emoji = ''${rofi} -modi "emoji:rofimoji" -show emoji'';
      screenshot = lib.getExe pkgs.grimblast;
      media = lib.getExe pkgs.playerctl;
      # Wait for the pause before switching players. A late status change would
      # move the old player back to the front of playerctld's queue.
      cyclePlayer = lib.getExe (
        pkgs.writeShellApplication {
          name = "cycle-player";
          runtimeInputs = [
            pkgs.playerctl
            pkgs.systemd
            pkgs.jq
            pkgs.libnotify
          ];
          text = ''
            notify() {
              notify-send --transient -a "Media keys" -t 2000 -i multimedia-player \
                -h string:x-canonical-private-synchronous:cycle-player "Media keys control" "$1"
            }

            mapfile -t players < <(
              busctl --user --json=short get-property org.mpris.MediaPlayer2.playerctld \
                /org/mpris/MediaPlayer2 com.github.altdesktop.playerctld PlayerNames 2>/dev/null |
                jq -r '.data[] | ltrimstr("org.mpris.MediaPlayer2.")'
            )
            if [ "''${#players[@]}" -lt 2 ]; then
              notify "No other player"
              exit 0
            fi
            current=''${players[0]}
            next=''${players[1]}

            resume=false
            if [ "$(playerctl --player="$current" status 2>/dev/null)" = Playing ]; then
              resume=true
              playerctl --player="$current" pause
              for _ in $(seq 20); do
                [ "$(playerctl --player="$current" status 2>/dev/null)" = Playing ] || break
                sleep 0.05
              done
              sleep 0.2
            fi

            playerctld shift
            if [ "$resume" = true ]; then
              playerctl --player="$next" play
            fi

            notify "$(playerctl --player="$next" metadata --format '{{playerName}}: {{title}}' 2>/dev/null || echo "$next")"
          '';
        }
      );

      osd = lib.getExe' config.services.swayosd.package "swayosd-client";
      keyCmd = {
        volumeUp = "${osd} --output-volume +5";
        volumeDown = "${osd} --output-volume -5";
        mute = "${osd} --output-volume mute-toggle";
        micUp = "${osd} --input-volume +5";
        micDown = "${osd} --input-volume -5";
        micMute = "${osd} --input-volume mute-toggle";
        brightnessUp = "${osd} --brightness +5";
        brightnessDown = "${osd} --brightness -5";
      };

      # Shown by the SUPER + ? cheat sheet; binds without one are left out.
      bindDescriptions = {
        "SUPER + B" = "Browser";
        "SUPER + T" = "Terminal";
        "SUPER + M" = "Music";
        "SUPER + C" = "Rex Rune";
        "SUPER + O" = "Open… (then a letter)";
        "SUPER + SHIFT + B" = "Move window to browser";
        "SUPER + SHIFT + T" = "Move window to terminal";
        "SUPER + SHIFT + M" = "Move window to music";
        "SUPER + SHIFT + C" = "Move window to Rex Rune";
        "SUPER + Q" = "Close window";
        "SUPER + V" = "Toggle floating";
        "SUPER + F" = "Toggle fullscreen";
        "SUPER + SHIFT + F" = "Toggle maximized";
        "SUPER + E" = "Toggle split direction";
        "SUPER + Tab" = "Previous workspace";
        "SUPER + grave" = "Next window";
        "SUPER + SHIFT + grave" = "Previous window";
        "SUPER + bracketleft" = "Focus previous monitor";
        "SUPER + bracketright" = "Focus next monitor";
        "SUPER + Return" = "New terminal";
        "SUPER + Space" = "App launcher";
        "SUPER + period" = "Emoji picker";
        "SUPER + SHIFT + slash" = "This cheat sheet";
        "SUPER + SHIFT + W" = "Toggle Waybar";
        "SUPER + N" = "Notification center";
        "SUPER + XF86AudioPlay" = "Next media player";
        "SUPER + SHIFT + V" = "Clipboard history";
        "SUPER + H" = "Focus left (or arrows)";
        "SUPER + L" = "Focus right";
        "SUPER + K" = "Focus up";
        "SUPER + J" = "Focus down";
        "SUPER + SHIFT + H" = "Move window left (or arrows)";
        "SUPER + SHIFT + L" = "Move window right";
        "SUPER + SHIFT + K" = "Move window up";
        "SUPER + SHIFT + J" = "Move window down";
        "SUPER + CTRL + H" = "Shrink width (or arrows)";
        "SUPER + CTRL + L" = "Grow width";
        "SUPER + CTRL + K" = "Shrink height";
        "SUPER + CTRL + J" = "Grow height";
        "SUPER + Escape" = "Lock screen";
        "SUPER + 1" = "Workspace 1–10 (1…0)";
        "SUPER + SHIFT + 1" = "Move window to workspace 1–10 (1…0)";
        "SUPER + ALT + 1" = "Move workspace to monitor 1, 2…";
        "SUPER + S" = "Toggle scratchpad";
        "SUPER + SHIFT + S" = "Move window to scratchpad";
        "Print" = "Screenshot area";
        "SHIFT + Print" = "Screenshot window";
        "SUPER + Print" = "Screenshot monitor";
        "SUPER + mouse:272" = "Drag to move window";
        "SUPER + mouse:273" = "Drag to resize window";
      };

      mkBindOpts = keys: dispatch: opts: {
        _args = [
          keys
          (mkLuaInline dispatch)
          (
            opts
            // lib.optionalAttrs (bindDescriptions ? ${keys}) {
              description = bindDescriptions.${keys};
            }
          )
        ];
      };
      mkBind = keys: dispatch: mkBindOpts keys dispatch { };

      cheatSheet = lib.getExe (
        pkgs.writeShellApplication {
          name = "hypr-keybinds";
          text = ''
            ${lib.getExe' config.wayland.windowManager.hyprland.finalPackage "hyprctl"} binds -j \
              | ${lib.getExe pkgs.jq} -r '
                def mods: [
                  (if . / 64 | floor % 2 == 1 then "SUPER" else empty end),
                  (if . / 4 | floor % 2 == 1 then "CTRL" else empty end),
                  (if . / 8 | floor % 2 == 1 then "ALT" else empty end),
                  (if . % 2 == 1 then "SHIFT" else empty end)
                ];
                .[] | select(.has_description)
                | ((.modmask | mods) + [.key] | join(" + ")) as $keys
                | (if .submap == "" then $keys else "SUPER + O, \($keys)" end) as $keys
                | "\($keys)\t\(.description)"' \
              | ${lib.getExe' pkgs.util-linux "column"} -t -s $'\t' \
              | ${rofi} -dmenu -i -no-custom -no-show-icons -p 󰌌 \
                  -theme-str 'window { width: 820px; } listview { lines: 14; }'
          '';
        }
      );
      execDsp = cmd: "hl.dsp.exec_cmd(${builtins.toJSON cmd})";
      # Hyprland 0.56 creates workspaces from `focus` as non-empty, so
      # `on_created_empty` never fires. Launch the program here instead.
      wsFocusBody = name: program: ''
        local created = hl.get_workspace("name:${name}") == nil
        hl.dispatch(hl.dsp.focus({ workspace = "name:${name}" }))
        if created then
          hl.dispatch(${execDsp program})
        end'';
      wsFocus = name: program: "function()\n${wsFocusBody name program}\nend";
      wsMove = name: ''hl.dsp.window.move({ workspace = "name:${name}" })'';

      # Occasional apps live behind SUPER + O ("open"), then a letter;
      # SHIFT + letter sends the active window there instead.
      appsSubmap = [
        {
          key = "D";

          name = "discord";
          desc = "Discord";
          program = discord;
        }
        {
          key = "S";

          name = "steam";
          desc = "Steam";
          program = steam;
        }
        {
          key = "B";

          name = "bambu-studio";
          desc = "Bambu Studio";
          program = bambu-studio;
        }
        {
          key = "O";

          name = "obsidian";
          desc = "Obsidian";
          program = obsidian;
        }
        {
          key = "X";

          name = "twitter";
          desc = "X";
          program = twitter;
        }
        {
          key = "P";

          name = "_1password";
          desc = "1Password";
          program = _1password;
        }
        {
          key = "F";

          name = "file-manager";
          desc = "File manager";
          program = fileManager;
        }
        {
          key = "T";

          name = "telegram";
          desc = "Telegram";
          program = telegram;
        }
        {
          key = "W";

          name = "whatsapp";
          desc = "WhatsApp";
          program = whatsapp;
        }
      ];
      submapReset = ''hl.dispatch(hl.dsp.submap("reset"))'';
      focusDir = dir: ''hl.dsp.focus({ direction = "${dir}" })'';
      moveDir = dir: ''hl.dsp.window.move({ direction = "${dir}" })'';

    in
    {
      wayland.windowManager.hyprland.settings = {
        define_submap = {
          _args = [
            "open"
            (mkLuaInline (
              "function()\n"
              + lib.concatMapStrings (app: ''
                hl.bind("${app.key}", function()
                ${submapReset}
                ${wsFocusBody app.name app.program}
                end, { description = ${builtins.toJSON app.desc} })
                hl.bind("SHIFT + ${app.key}", function()
                ${submapReset}
                hl.dispatch(${wsMove app.name})
                end, { description = ${builtins.toJSON "Move window to ${app.desc}"} })
              '') appsSubmap
              + ''
                hl.bind("Escape", hl.dsp.submap("reset"), { description = "Leave open menu" })
                end''
            ))
          ];
        };

        bind =
          let
            moveWorkspaceToMonitor = lib.imap1 (
              index: monitor:
              mkBind "SUPER + ALT + ${toString index}" "hl.dsp.workspace.move({ monitor = ${builtins.toJSON monitor.name} })"
            ) cfg.monitors;

            workspaceNumbers = builtins.genList (
              i:
              let
                n = i + 1;
                key = if n == 10 then "0" else toString n;
              in
              mkBind "SUPER + ${key}" "hl.dsp.focus({ workspace = ${toString n} })"
            ) 10;

            moveToWorkspaceNumbers = builtins.genList (
              i:
              let
                n = i + 1;
                key = if n == 10 then "0" else toString n;
              in
              mkBind "SUPER + SHIFT + ${key}" "hl.dsp.window.move({ workspace = ${toString n} })"
            ) 10;

            resizeBinds =
              lib.concatMap
                (
                  {
                    keys,
                    x,
                    y,
                  }:
                  map (
                    key:
                    mkBindOpts "SUPER + CTRL + ${key}"
                      "hl.dsp.window.resize({ x = ${toString x}, y = ${toString y}, relative = true })"
                      { repeating = true; }
                  ) keys
                )
                [
                  {
                    keys = [
                      "left"
                      "H"
                    ];
                    x = -40;
                    y = 0;
                  }
                  {
                    keys = [
                      "right"
                      "L"
                    ];
                    x = 40;
                    y = 0;
                  }
                  {
                    keys = [
                      "up"
                      "K"
                    ];
                    x = 0;
                    y = -40;
                  }
                  {
                    keys = [
                      "down"
                      "J"
                    ];
                    x = 0;
                    y = 40;
                  }
                ];
          in
          moveWorkspaceToMonitor
          ++ [
            (mkBind "SUPER + B" (wsFocus "browser" browser))
            (mkBind "SUPER + T" (wsFocus "terminal" terminal))
            (mkBind "SUPER + M" (wsFocus "music" music))
            (mkBind "SUPER + C" (wsFocus "rex" rex))
            (mkBind "SUPER + O" ''hl.dsp.submap("open")'')

            (mkBind "SUPER + SHIFT + B" (wsMove "browser"))
            (mkBind "SUPER + SHIFT + T" (wsMove "terminal"))
            (mkBind "SUPER + SHIFT + M" (wsMove "music"))
            (mkBind "SUPER + SHIFT + C" (wsMove "rex"))

            (mkBind "SUPER + Q" "hl.dsp.window.close()")
            (mkBind "SUPER + V" ''hl.dsp.window.float({ action = "toggle" })'')
            (mkBind "SUPER + F" ''hl.dsp.window.fullscreen({ mode = "fullscreen", action = "toggle" })'')
            (mkBind "SUPER + SHIFT + F" ''hl.dsp.window.fullscreen({ mode = "maximized", action = "toggle" })'')
            (mkBind "SUPER + E" ''hl.dsp.layout("togglesplit")'')
            (mkBind "SUPER + Tab" ''hl.dsp.focus({ workspace = "previous" })'')
            (mkBind "SUPER + grave" "hl.dsp.window.cycle_next()")
            (mkBind "SUPER + SHIFT + grave" "hl.dsp.window.cycle_next({ next = false })")
            (mkBind "SUPER + bracketleft" ''hl.dsp.focus({ monitor = "-1" })'')
            (mkBind "SUPER + bracketright" ''hl.dsp.focus({ monitor = "+1" })'')
            (mkBind "SUPER + Return" (execDsp terminal))
            (mkBind "SUPER + Space" (execDsp launcher))
            (mkBind "SUPER + period" (execDsp emoji))
            (mkBind "SUPER + SHIFT + slash" (execDsp "${cheatSheet}"))
            (mkBind "SUPER + SHIFT + W" (execDsp "pkill ${builtins.baseNameOf menuBar} || ${menuBar}"))

            (mkBind "SUPER + left" (focusDir "left"))
            (mkBind "SUPER + right" (focusDir "right"))
            (mkBind "SUPER + up" (focusDir "up"))
            (mkBind "SUPER + down" (focusDir "down"))
            (mkBind "SUPER + H" (focusDir "left"))
            (mkBind "SUPER + L" (focusDir "right"))
            (mkBind "SUPER + K" (focusDir "up"))
            (mkBind "SUPER + J" (focusDir "down"))

            (mkBind "SUPER + SHIFT + left" (moveDir "left"))
            (mkBind "SUPER + SHIFT + right" (moveDir "right"))
            (mkBind "SUPER + SHIFT + up" (moveDir "up"))
            (mkBind "SUPER + SHIFT + down" (moveDir "down"))
            (mkBind "SUPER + SHIFT + H" (moveDir "left"))
            (mkBind "SUPER + SHIFT + L" (moveDir "right"))
            (mkBind "SUPER + SHIFT + K" (moveDir "up"))
            (mkBind "SUPER + SHIFT + J" (moveDir "down"))
          ]
          ++ resizeBinds
          ++ [ (mkBind "SUPER + Escape" (execDsp "loginctl lock-session")) ]
          ++ [
            (mkBind "SUPER + N" (
              execDsp "${lib.getExe' config.services.swaync.package "swaync-client"} --toggle-panel --skip-wait"
            ))
          ]
          ++ [ (mkBind "SUPER + SHIFT + V" (execDsp (lib.getExe config.cliphist.picker))) ]
          ++ workspaceNumbers
          ++ [
            (mkBind "SUPER + S" ''hl.dsp.workspace.toggle_special("scratchpad")'')
          ]
          ++ moveToWorkspaceNumbers
          ++ [
            (mkBind "SUPER + SHIFT + S" ''hl.dsp.window.move({ workspace = "special:scratchpad" })'')

            (mkBind "SUPER + mouse_down" ''hl.dsp.focus({ workspace = "e+1" })'')
            (mkBind "SUPER + mouse_up" ''hl.dsp.focus({ workspace = "e-1" })'')

            # Force rectangular selection. Grim's window capture can hang on Hyprland
            # 0.56 and leave the screenshot lock behind.
            (mkBind "Print" (execDsp "SLURP_RECTS= ${screenshot} copysave area"))
            (mkBind "SHIFT + Print" (execDsp "${screenshot} copysave active"))
            (mkBind "SUPER + Print" (execDsp "${screenshot} copysave output"))

            (mkBindOpts "SUPER + mouse:272" "hl.dsp.window.drag()" { mouse = true; })
            (mkBindOpts "SUPER + mouse:273" "hl.dsp.window.resize()" { mouse = true; })

            (mkBindOpts "XF86AudioRaiseVolume" (execDsp keyCmd.volumeUp) {
              locked = true;
              repeating = true;
            })
            (mkBindOpts "XF86AudioLowerVolume" (execDsp keyCmd.volumeDown) {
              locked = true;
              repeating = true;
            })
            (mkBindOpts "SUPER + XF86AudioRaiseVolume" (execDsp keyCmd.micUp) {
              locked = true;
              repeating = true;
            })
            (mkBindOpts "SUPER + XF86AudioLowerVolume" (execDsp keyCmd.micDown) {
              locked = true;
              repeating = true;
            })

            (mkBindOpts "XF86MonBrightnessUp" (execDsp keyCmd.brightnessUp) {
              locked = true;
              repeating = true;
            })
            (mkBindOpts "XF86MonBrightnessDown" (execDsp keyCmd.brightnessDown) {
              locked = true;
              repeating = true;
            })

            (mkBindOpts "XF86AudioMute" (execDsp keyCmd.mute) {
              locked = true;
            })
            (mkBindOpts "XF86AudioMicMute" (execDsp keyCmd.micMute) {
              locked = true;
            })
            (mkBindOpts "XF86AudioPlay" (execDsp "${media} play-pause") { locked = true; })
            (mkBind "SUPER + XF86AudioPlay" (execDsp "${cyclePlayer}"))
            # Bluetooth headsets (AirPods over AVRCP) send Pause separately from Play.
            (mkBindOpts "XF86AudioPause" (execDsp "${media} pause") { locked = true; })
            (mkBindOpts "XF86AudioPrev" (execDsp "${media} previous") { locked = true; })
            (mkBindOpts "XF86AudioNext" (execDsp "${media} next") { locked = true; })
            (mkBindOpts "XF86AudioStop" (execDsp "${media} stop") { locked = true; })
          ];
      };
    };
}
