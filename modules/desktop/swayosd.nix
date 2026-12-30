{ self, ... }:
{
  flake.modules.homeManager.swayosd =
    { config, pkgs, ... }:
    let
      c = config.lib.stylix.colors.withHashtag;
    in
    {
      imports = [ self.modules.homeManager.stylix ];

      services.swayosd = {
        enable = true;
        topMargin = 0.85;
        stylePath = pkgs.writeText "swayosd-style.css" ''
          window#osd {
            border-radius: 12px;
            border: 2px solid ${c.base0D};
            background: alpha(${c.base00}, 0.85);
          }

          window#osd #container {
            margin: 14px 18px;
          }

          window#osd image,
          window#osd label {
            color: ${c.base05};
            font-family: "${config.stylix.fonts.monospace.name}";
          }

          window#osd progressbar:disabled,
          window#osd image:disabled {
            opacity: 0.4;
          }

          window#osd progressbar,
          window#osd segmentedprogress {
            min-height: 6px;
            border-radius: 999px;
            background: transparent;
            border: none;
          }

          window#osd trough,
          window#osd segment {
            min-height: inherit;
            border-radius: inherit;
            border: none;
            background: ${c.base02};
          }

          window#osd progress,
          window#osd segment.active {
            min-height: inherit;
            border-radius: inherit;
            border: none;
            background: ${c.base0D};
          }
        '';
      };

      # swayosd 0.3.2 panics on a dropped PulseAudio connection and stays alive
      # with a closed channel. Restart it whenever pipewire-pulse restarts.
      systemd.user.services.swayosd.Unit = {
        PartOf = [ "pipewire-pulse.service" ];
        After = [ "pipewire-pulse.service" ];
      };
    };
}
