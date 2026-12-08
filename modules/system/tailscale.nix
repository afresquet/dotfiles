# Tailscale on every machine: the service, plus each platform's way of joining
# the tailnet with the auth key.
{ inputs, ... }:
let
  upFlags = [ "--ssh" ];
in
{
  flake.modules.nixos.tailscale =
    { config, ... }:
    {
      imports = [ inputs.agenix.nixosModules.default ];

      age.secrets.tailscale-auth.file = ../../secrets/tailscale-auth.age;

      services.tailscale = {
        enable = true;
        openFirewall = true;
        authKeyFile = config.age.secrets.tailscale-auth.path;
        extraUpFlags = upFlags;
        extraSetFlags = upFlags;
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
