# Values every host and aspect shares, read from the flake-parts scope as
# `config.meta.<name>` (aspect files close over it).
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
        `tailscale status --self --json | jq -r .MagicDNSSuffix`. Per-host IPs
        are not stored: anything that needs an address uses an FQDN like
        "alvaros-mac-mini.<tailnet>" or discovers it at runtime with
        `tailscale ip -4`.
      '';
    };

    domain = mkOption {
      type = types.str;
      default = "home.afresquet.com";
      description = ''
        Suffix of the Pi's services (`<service>.<domain>`), served over HTTPS
        with a Let's Encrypt wildcard certificate. Only Pi-hole resolves it,
        to the Pi's tailnet IP: there are no public records.
      '';
    };

    # The person the machines belong to.
    user = {
      name = mkOption {
        type = types.str;
        default = "afresquet";
        description = ''
          Login name, the default `system.primaryUser` (NixOS, nix-darwin)
          and `home.username`. A host with another account (the Pi's `pi`,
          the work MacBook's) sets `system.primaryUser`, and its home config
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
      # Each agent's aspect adds it to the `agents` registry (modules/ai/agents);
      # the options this is the default of check the name.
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

    # Read by SDDM (through services.xserver.xkb) and by Hyprland, whose
    # home-manager config cannot see the NixOS options.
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

    # The Mac mini's monitoring daemons, which the Pi proxies to and ships logs
    # to.
    ports = mkOption {
      type = types.attrsOf types.port;
      default = {
        grafana = 3000;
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
