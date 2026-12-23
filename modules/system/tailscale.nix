{
  inputs,
  self,
  config,
  ...
}:
let
  inherit (config) meta;
  upFlags = [ "--ssh" ];
  operator = config: "--operator=${config.system.primaryUser}";
in
{
  flake.modules.nixos.tailscale-client =
    { config, ... }:
    {
      imports = [ self.modules.nixos.primary-user ];
      services.tailscale = {
        enable = true;
        openFirewall = true;
        extraSetFlags = [ (operator config) ];
      };
    };

  flake.modules.nixos.tailscale =
    { lib, config, ... }:
    {
      imports = [
        inputs.agenix.nixosModules.default
        self.modules.nixos.tailscale-client
      ];

      options.tailscale.authKey = lib.mkOption {
        type = lib.types.path;
        default = ../../secrets/tailscale-auth.age;
        description = ''
          agenix file with the auth key the node first joins with. A key
          created with tags in the admin console makes a tagged node, owned by
          the tailnet rather than the user, with no key expiry.
        '';
      };

      config = {
        age.secrets.tailscale-auth.file = config.tailscale.authKey;

        services.tailscale = {
          authKeyFile = config.age.secrets.tailscale-auth.path;
          extraUpFlags = upFlags ++ [ (operator config) ];
          extraSetFlags = lib.mkBefore upFlags;
        };

        # Upstream's oneshot has no RemainAfterExit, so switch-to-configuration
        # skips it on extraSetFlags changes until the next reboot.
        systemd.services.tailscaled-set.serviceConfig.RemainAfterExit = true;

        # When another resolver owns resolv.conf, tailscaled can't install the search suffix.
        networking.search = [ meta.tailnet ];
      };
    };

  flake.modules.homeManager.tailscale =
    {
      lib,
      config,
      pkgs,
      ...
    }:
    let
      cfg = config.taildrop;
      graphical = cfg.openLinks || cfg.notify;
      target = if graphical then "graphical-session.target" else "default.target";

      receiver = pkgs.writeShellApplication {
        name = "taildrop-receive";
        runtimeInputs =
          with pkgs;
          [
            coreutils
            tailscale
          ]
          ++ lib.optionals cfg.openLinks [
            gnused
            xdg-utils
          ]
          ++ lib.optional cfg.notify libnotify;
        runtimeEnv = {
          TAILDROP_OPEN_LINKS = if cfg.openLinks then "1" else "0";
          TAILDROP_NOTIFY = if cfg.notify then "1" else "0";
        };
        text = builtins.readFile ./taildrop-receive.sh;
      };
    in
    {
      options.taildrop = {
        openLinks = lib.mkEnableOption "opening single-URL Taildrop files in the browser";
        notify = lib.mkEnableOption "desktop notifications when Taildrop receives a file";
      };

      config = lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
        home.packages = [ receiver ];

        systemd.user.services.taildrop-receive = {
          Unit = {
            Description =
              if cfg.openLinks then
                "Receive Taildrop files into Downloads and open shared links"
              else
                "Receive Taildrop files into Downloads";
          }
          // lib.optionalAttrs graphical {
            PartOf = [ target ];
            After = [ target ];
          };
          Service = {
            ExecStart = lib.getExe receiver;
            Restart = "always";
            RestartSec = 5;
          };
          Install.WantedBy = [ target ];
        };
      };
    };

  flake.modules.darwin.tailscale =
    {
      lib,
      config,
      pkgs,
      ...
    }:
    let
      tailscale = lib.getExe config.services.tailscale.package;
    in
    {
      imports = [ inputs.agenix.darwinModules.default ];

      age.secrets.tailscale-auth.file = ../../secrets/tailscale-auth.age;

      services.tailscale.enable = true;

      # macOS gets a supplemental resolver from tailscaled but no search domain.
      networking = {
        knownNetworkServices = [
          "Ethernet"
          "Wi-Fi"
        ];
        search = [ meta.tailnet ];
      };

      # nix-darwin only runs its fixed set of activation slots, so this goes
      # into postActivation. Same states as NixOS's tailscaled-autoconnect: only
      # enroll when the daemon says it needs a login, never on a running node.
      system.activationScripts.postActivation.text = lib.mkAfter ''
        state=$(${tailscale} status --json --peers=false 2>/dev/null \
          | ${lib.getExe pkgs.jq} -r .BackendState || true)
        case "$state" in
          NeedsLogin|NeedsMachineAuth|Stopped)
            echo "tailscale: state $state, sending auth key" >&2
            ${tailscale} up \
              --auth-key=file:${config.age.secrets.tailscale-auth.path} \
              ${lib.escapeShellArgs upFlags} \
              || true
            ;;
        esac
      '';
    };
}
