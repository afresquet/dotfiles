{ lib, ... }:
let
  inherit (lib) mkOption types;
in
{
  options.meta = {
    tailnet = mkOption {
      type = types.str;
      default = "tail606ad7.ts.net";
      description = ''
        Tailscale MagicDNS suffix. Find with
        `tailscale status --self --json | jq -r .MagicDNSSuffix`. Prefer an FQDN like
        "alvaros-mac-mini.<tailnet>" or discover the address at runtime with
        `tailscale ip -4`.
      '';
    };

    piAddress = mkOption {
      type = types.str;
      default = "100.85.40.30";
      description = "Pi Tailscale IPv4 address for the Mini’s source restrictions and Dad’s hosts file.";
    };

    dadAddress = mkOption {
      type = types.str;
      default = "100.89.124.110";
      description = "Dad-Server Tailscale IPv4 address.";
    };

    macMiniAddress = mkOption {
      type = types.str;
      default = "100.112.167.16";
      description = "Mac mini Tailscale IPv4 address for service bindings and proxy upstreams.";
    };

    domain = mkOption {
      type = types.str;
      default = "home.afresquet.com";
      description = ''
        Suffix of the Pi's services (`<service>.<domain>`), served over HTTPS
        with a Let's Encrypt wildcard certificate. Pi-hole points these names
        at the Pi. Public DNS points Jellyfin at the Mini's Tailscale IP.
      '';
    };

    user = {
      name = mkOption {
        type = types.str;
        default = "afresquet";
        description = ''
          Login name, the default `system.primaryUser` and `home.username`.
          A host with another account (the Pi) sets `system.primaryUser`, and its home config
          reads it from there.
        '';
      };

      description = mkOption {
        type = types.str;
        default = "Alvaro Fresquet";
        description = "Display name (GECOS) of the desktops' user, shown by SDDM.";
      };
    };

    agent = mkOption {
      type = types.str;
      default = "antigravity";
      description = ''
        Coding agent the unattended sessions run unless they name their own
        (`agentTelegram.agent`, `githubAgent.agent`). Each has its own
        credentials, so switching needs those in place first.
      '';
    };

    repo = mkOption {
      type = types.str;
      default = "github:afresquet/dotfiles";
      description = "Flake reference of this repository on GitHub.";
    };

    keyboard = {
      layout = mkOption {
        type = types.str;
        default = "us,ua";
        description = "XKB layouts, switched with Alt+Shift.";
      };

      variant = mkOption {
        type = types.str;
        default = "altgr-intl,";
        description = "XKB variants, one per layout: international on the US one only.";
      };

      options = mkOption {
        type = types.str;
        default = "lv3:ralt_switch,grp:alt_shift_toggle";
        description = "XKB options.";
      };
    };

    font = mkOption {
      type = types.str;
      default = "Hack Nerd Font";
      description = "Font family of the greeter and, in its Mono variant, of everything Stylix themes.";
    };

    ports = mkOption {
      type = types.attrsOf types.port;
      default = {
        grafana = 3001; # Homepage uses 3000.
        prometheus = 9090;
        loki = 3100;
      };
    };

    wallpaper = mkOption {
      type = types.path;
      default = ../assets/wallpaper.png;
    };

    keys = mkOption {
      type = types.attrsOf types.str;
      default = import ../secrets/keys.nix;
      description = "SSH public keys by machine or person (secrets/keys.nix).";
    };
  };
}
