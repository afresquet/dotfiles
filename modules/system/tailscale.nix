# Tailscale on every machine: the service, plus each platform's way of joining
# the tailnet with the auth key.
{ inputs, config, ... }:
let
  inherit (config) meta;
  upFlags = [ "--ssh" ];
in
{
  flake.modules.nixos.tailscale =
    { lib, config, ... }:
    {
      imports = [ inputs.agenix.nixosModules.default ];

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
          enable = true;
          openFirewall = true;
          authKeyFile = config.age.secrets.tailscale-auth.path;
          extraUpFlags = upFlags;
          extraSetFlags = upFlags;
        };

        # Short tailnet names (`ssh pi@home-server`): tailscaled's own search
        # domain never lands on a host whose resolv.conf another DNS server owns
        # (the Pi's Pi-hole), so set it for every NixOS host.
        networking.search = [ meta.tailnet ];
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

      # The open-source tailscaled only installs a supplemental resolver for
      # ts.net on macOS, no search domain, so short names never get the suffix.
      # nix-darwin applies it per network service; DNS servers stay from DHCP.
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
