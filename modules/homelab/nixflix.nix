{ inputs, ... }:
{
  # Nixflix (github:kiriwalawren/nixflix) runs the media stack and configures
  # each app through its API from what is declared here: root folders, download
  # clients, indexers, Prowlarr's apps, Jellyfin's libraries. It is
  # authoritative: anything of those set up by hand in a UI and missing here is
  # deleted on the next start. The service aspects (arr, qbittorrent, jellyfin,
  # slskd, navidrome, vpn) each enable their part and import this one, and stay
  # on nixflix's defaults wherever they don't need something else.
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
        # Caddy (the caddy aspect) proxies them, as every other Pi service.
        caddy.enable = false;
        nginx.enable = false;
      };

      # The group everything that reads or writes the library shares, with
      # nixflix's own gid. Set here because its slskd module forces the whole
      # group to `{ }`, which drops that gid.
      users.groups.media = lib.mkOverride 49 { gid = config.nixflix.globals.gids.media; };
    };
}
