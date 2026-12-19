{ self, ... }:
{
  flake.modules.nixos.server = {
    imports = with self.modules.nixos; [
      base
      pihole
      caddy
      dashboard
      monitoring
    ];
  };
}
