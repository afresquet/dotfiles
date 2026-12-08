{ self, ... }:
{
  flake.modules.nixos.slskd =
    { lib, config, ... }:
    let
      cfg = config.slskd;
      inherit (config.vpn) namespace;

      # Soulseek peer port. Mullvad doesn't forward ports, so inbound peer
      # connections from the open internet won't reach it; outbound-initiated
      # transfers still work, with fewer peers. Same caveat as qBittorrent.
      peerPort = 50300;
      # Config, database and logs, mounted as /app. On the NVMe; the downloads
      # go to the HDD so a big haul can't fill the root partition.
      dataDir = "/var/lib/slskd";
      # Partial downloads, moved to `downloadsDir` on completion.
      incompleteDir = "/mnt/hdd/downloads/soulseek-incomplete";
      # Mounted read-only at /music and shared with Soulseek peers. Sharing is
      # what gets past the leecher rules most users set ("reject users sharing
      # <N files").
      sharedMusicDir = "/mnt/hdd/media/music";
    in
    {
      imports = [
        self.modules.nixos.podman
        self.modules.nixos.vpn
        self.modules.nixos.media-group
        self.modules.nixos.caddy
        self.modules.nixos.dashboard
      ];

      # What Explo needs to drive slskd and pick up what it downloads.
      options.slskd = {
        webuiPort = lib.mkOption {
          type = lib.types.port;
          default = 5030;
          readOnly = true;
          description = "slskd web UI / REST API port.";
        };

        downloadsDir = lib.mkOption {
          type = lib.types.str;
          default = "/mnt/hdd/downloads/soulseek";
          readOnly = true;
          description = ''
            Completed downloads, mounted as /downloads. Owned `slskd:media 2775`
            so other media-group consumers (Explo, Lidarr) can read and hardlink
            without tripping the kernel's protected_hardlinks check.
          '';
        };
      };

      config = {
        # The image runs as root unless given --user, and a Soulseek client
        # talks to strangers all day. Its own account instead, with media as
        # its group so what it downloads is the library's to move. Static
        # because the container needs the number at evaluation time.
        users.users.slskd = {
          isSystemUser = true;
          uid = 401;
          group = "media";
          home = dataDir;
          description = "slskd";
        };

        systemd.tmpfiles.rules = [
          # Owner-only: slskd.yml holds plaintext Soulseek and WebUI credentials
          # written under SLSKD_UMASK=0002.
          "d ${dataDir}      0700 slskd media -"
          # Takes over what it wrote back when it ran as root.
          "Z ${dataDir}      -    slskd media -"
          # Setgid + media group so anything Explo/Lidarr later hardlinks out of
          # here keeps a sensible group. Same shape as /mnt/hdd/downloads/torrents.
          # What's already inside is group-writable (umask 0002 below).
          "d ${cfg.downloadsDir} 2775 slskd media -"
          "d ${incompleteDir} 2775 slskd media -"
        ];
        virtualisation.oci-containers.containers.slskd = {
          image = "docker.io/slskd/slskd:latest";
          autoStart = true;
          volumes = [
            "${dataDir}:/app"
            "${cfg.downloadsDir}:/downloads"
            "${incompleteDir}:/incomplete"
            "${sharedMusicDir}:/music:ro"
          ];
          environment = {
            TZ = config.time.timeZone;
            # The slskd image's /entrypoint.sh does `umask "$SLSKD_UMASK"` before
            # exec'ing slskd (default 0022 in the Dockerfile). A container-level
            # podman --umask flag only sets umask on tini, then gets clobbered
            # here. 0002 keeps group write so Lidarr (in media group) can
            # move/delete completed files into /mnt/hdd/media/music.
            SLSKD_UMASK = "0002";
            # Lets the web UI persist slskd.yml edits — without this slskd is
            # read-only at runtime and config has to be hand-edited on disk.
            SLSKD_REMOTE_CONFIGURATION = "true";
            # Point slskd at the HDD-backed dirs (overrides slskd.yml). Without
            # these, completed and partial downloads land under /app on the
            # NVMe and can blow up the root partition on a big haul.
            SLSKD_DOWNLOADS_DIR = "/downloads";
            SLSKD_INCOMPLETE_DIR = "/incomplete";
            # Advertise /music as a share. The bind mount is :ro so slskd can't
            # write here even if it tried — the share is purely outbound serving.
            SLSKD_SHARED_DIR = "/music";
          };
          extraOptions = [
            # In the VPN namespace, so Soulseek peer traffic exits via Mullvad
            # (same privacy story as qBittorrent). Caddy on the host reaches
            # the UI at the namespace's address.
            "--network=ns:/var/run/netns/${namespace}"
            "--dns=1.1.1.1"
            "--cgroups=split"
            "--cap-drop=ALL"
            "--security-opt=no-new-privileges"
            # The entrypoint's --user mode: no usermod or chown, it just sets
            # SLSKD_UMASK and execs slskd as this uid and gid.
            "--user=${toString config.users.users.slskd.uid}:${toString config.users.groups.media.gid}"
          ];
        };

        # Tie podman-slskd's lifecycle to the namespace's unit so we don't try to
        # start before the namespace exists, and gate on the HDD mount.
        systemd.services.podman-slskd = {
          after = [ "${namespace}.service" ];
          bindsTo = [ "${namespace}.service" ];
          partOf = [ "${namespace}.service" ];
          wantedBy = [ "${namespace}.service" ];
          unitConfig.RequiresMountsFor = [ "/mnt/hdd" ];
        };

        vpnNamespaces.${namespace} = {
          # A mapping is also what opens the port on the namespace's side of the
          # bridge, which is how Caddy reaches the web UI.
          portMappings = [
            {
              from = cfg.webuiPort;
              to = cfg.webuiPort;
              protocol = "tcp";
            }
          ];
          # Accept inbound Soulseek peer port on wg0 — needed so DHT-like
          # outbound-initiated transfers don't drop after conntrack expires.
          vpn.allowedTCPPorts = [ peerPort ];
        };

        reverseProxy.services.slskd = {
          upstream = "${config.vpn.address}:${toString cfg.webuiPort}";
        };

        dashboard.services.slskd = {
          group = "Downloads";
          name = "slskd";
          icon = "slskd.png";
          description = "Soulseek client (Mullvad)";
        };
      };
    };
}
