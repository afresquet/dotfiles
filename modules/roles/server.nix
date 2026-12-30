{ self, config, ... }:
let
  inherit (config) meta;
in
{
  flake.modules.nixos.server =
    { lib, ... }:
    {
      imports = with self.modules.nixos; [
        core
        cachix
        overnight-upgrades
        monitoring-agent
        tailscale-client
      ];

      monitoring.serverHost = lib.mkDefault "home-server.${meta.tailnet}";
    };
}
