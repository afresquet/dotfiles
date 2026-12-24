{ inputs, ... }:
{
  # Nixflix reconciles services through their APIs on startup. It deletes
  # managed settings missing from Nix, including manually added clients and indexers.
  flake.modules.nixos.nixflix =
    { lib, config, ... }:
    {
      imports = [
        inputs.nixflix.nixosModules.default
        inputs.agenix.nixosModules.default
      ];

      nixflix = {
        enable = true;
        mediaDir = "/mnt/hdd/media";
        downloadsDir = "/mnt/hdd/downloads";
        serviceDependencies = [ "mnt-hdd.mount" ];
        caddy.enable = false;
        nginx.enable = false;
      };

      # Setup can otherwise write to the root filesystem when the disk is absent.
      systemd.services.nixflix-setup-dirs.unitConfig.RequiresMountsFor = [ "/mnt/hdd" ];

      users.groups.media = lib.mkOverride 49 { gid = config.nixflix.globals.gids.media; };
    };
}
