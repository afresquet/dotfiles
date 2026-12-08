{ inputs, self, ... }:
{
  flake.modules.nixos.explo =
    { config, ... }:
    let
      port = 7288;
      # Container-private state; its config/ holds the playlist cache and cover
      # art.
      dataDir = "/var/lib/explo";
      # Under Navidrome's MusicFolder, so the next scan picks the tracks up.
      musicDir = "/mnt/hdd/media/music/explo";
      # When slskd is wg-confined (default), Explo (host network) reaches it via
      # the namespace's host-side bridge address rather than 127.0.0.1.
      slskdUrl = "http://${config.vpn.address}:${toString config.slskd.webuiPort}";
    in
    {
      imports = [
        self.modules.nixos.podman
        self.modules.nixos.slskd
        self.modules.nixos.navidrome
        self.modules.nixos.vpn
        self.modules.nixos.media-group
        inputs.agenix.nixosModules.default
        self.modules.nixos.caddy
        self.modules.nixos.dashboard
      ];

      age.secrets.explo-env.file = ../../secrets/explo-env.age;

      # The image runs everything as root unless PUID/PGID are set. Its own
      # account instead, with media as its group so navidrome can read what it
      # downloads. Static because the container needs the number at
      # evaluation time.
      users.users.explo = {
        isSystemUser = true;
        uid = 402;
        group = "media";
        home = dataDir;
        description = "Explo";
      };

      systemd.tmpfiles.rules = [
        "d ${dataDir}        0700 explo media -"
        "d ${dataDir}/config 0700 explo media -"
        # Takes over what it wrote back when it ran as root.
        "Z ${dataDir}        -    explo media -"
        # Setgid so files Explo writes inherit the media group → navidrome can
        # read them via its media-group membership.
        "d ${musicDir}       2775 explo media -"
      ];

      systemd.services.podman-explo.unitConfig.RequiresMountsFor = [ "/mnt/hdd" ];
      virtualisation.oci-containers.containers.explo = {
        image = "ghcr.io/lumepart/explo:latest";
        autoStart = true;
        volumes = [
          # Container-private state, owned by explo through tmpfiles above.
          "${dataDir}/config:/opt/explo/config"
          # Shared with navidrome. Explo writes as PUID; the setgid+media
          # group on the dir keeps the group right.
          "${musicDir}:/data"
          # MIGRATE_DOWNLOADS=true moves files from slskd's download dir into
          # /data; needs the slskd dir mounted into Explo so the rename(2) is
          # cross-mount-aware. The path inside Explo (/slskd/) matches the
          # default SLSKD_DIR Explo reads from.
          "${config.slskd.downloadsDir}:/slskd"
        ];
        environmentFiles = [ config.age.secrets.explo-env.path ];
        environment = {
          TZ = config.time.timeZone;
          # start.sh remaps its explo user to these and runs the web UI and
          # explo through su-exec. Only crond and the yt-dlp self-update
          # stay root inside the container.
          PUID = toString config.users.users.explo.uid;
          PGID = toString config.users.groups.media.gid;
          WEB_UI = "true";
          # Navidrome speaks the Subsonic API.
          EXPLO_SYSTEM = "subsonic";
          SYSTEM_URL = "http://127.0.0.1:${toString config.navidrome.port}";
          DOWNLOAD_SERVICES = "slskd";
          SLSKD_URL = slskdUrl;
          MIGRATE_DOWNLOADS = "true";
        };
        extraOptions = [
          # Host network so SYSTEM_URL=http://127.0.0.1:4533 reaches Navidrome.
          # Port 7288 is firewalled externally (only 80 is allowed on
          # tailscale0); caddy proxies via host loopback.
          "--network=host"
          # Place the container payload inside the podman-explo.service cgroup
          # so cAdvisor's per-unit metrics reflect actual usage.
          "--cgroups=split"
        ];
      };

      reverseProxy.services.explo = {
        upstream = "127.0.0.1:${toString port}";
      };

      dashboard.services.explo = {
        group = "Media";
        name = "Explo";
        icon = "mdi-compass-outline";
        description = "ListenBrainz auto-discovery";
      };
    };
}
