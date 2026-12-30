{
  config,
  self,
  inputs,
  lib,
  ...
}:
let
  inherit (config.meta)
    keys
    piAddress
    macMiniAddress
    dadAddress
    ;
  ha = "/var/lib/home-assistant";
  recorder = "${ha}/home-assistant_v2.db";
  hdd = "/mnt/hdd";
  peers = {
    pi = {
      address = piAddress;
      key = keys.homeServerHost;
      receive.mini = "100G";
      schedule = "06:00";
      sources = [
        ha
        "/var/lib/grafana"
        "/var/lib/zigbee2mqtt"
        "/var/lib/couchdb"
        "/var/lib/pihole"
      ];
      exclude = [
        "/var/lib/pihole/pihole-FTL.db*"
        "/var/lib/grafana/plugins"
      ];
      databases = {
        home-assistant = recorder;
        grafana = "/var/lib/grafana/data/grafana.db";
      };
    };
    mini = {
      address = macMiniAddress;
      key = keys.alvarosMacMiniHost;
      receive = {
        pi = "100G";
        dad = "50G";
      };
      schedule = "07:00";
      sources = [
        "/var/lib/navidrome"
        "/var/lib/jellyfin"
        "/var/lib/sonarr"
        "/var/lib/radarr"
        "/var/lib/prowlarr"
        "/var/lib/bazarr"
        "/var/lib/seerr"
        "/var/lib/qBittorrent"
        "/var/lib/slskd"
        "/var/lib/aurral"
        "/var/lib/music-assistant"
        "${hdd}/backups/git-server/20*"
      ];
      exclude = [
        "/var/lib/jellyfin/metadata"
        "/var/lib/jellyfin/log"
        "/var/lib/navidrome/artwork"
        "/var/lib/jellyfin/data/trickplay"
        "/var/lib/jellyfin/data/SQLiteBackups"
        "/var/lib/*/cache"
        "/var/lib/*/logs"
      ];
      databases = {
        navidrome = "/var/lib/navidrome/navidrome.db";
        jellyfin = "/var/lib/jellyfin/data/jellyfin.db";
        sonarr = "/var/lib/sonarr/sonarr.db";
        radarr = "/var/lib/radarr/radarr.db";
        prowlarr = "/var/lib/prowlarr/prowlarr.db";
      };
    };
    dad = {
      address = dadAddress;
      key = keys.dadServerHost;
      receive = {
        pi = "20G";
        mini = "25G";
      };
      schedule = "08:00";
      sources = [ ha ];
      exclude = [ ];
      databases.home-assistant = recorder;
    };
  };
  aspect =
    name: peer:
    { config, pkgs, ... }:
    let
      destinations = lib.filterAttrs (_: other: other.receive ? ${name}) peers;
      knownHosts = pkgs.writeText "borg-known-hosts" (
        lib.concatMapStrings (other: "[${other.address}]:2222 ${other.key}\n") (lib.attrValues destinations)
      );
      repos = lib.mapAttrs (source: quota: {
        inherit quota;
        path = "${if name == "mini" then "${hdd}/backups" else "/var/lib"}/borg/${source}";
        user = "borg-${source}";
        group = "borg-${source}";
        authorizedKeys = [ peers.${source}.key ];
        allowSubRepos = false;
      }) peer.receive;
      storage = lib.optionalAttrs (name == "mini") {
        RequiresMountsFor = [ hdd ];
        AssertPathIsMountPoint = hdd;
      };
      metrics = "/var/lib/borgmatic-metrics";
      inherit (config.monitoring) targetHost exporters;
      success = ''borgmatic_last_success_seconds{job="node",instance="${targetHost}:${toString exporters.node.port}"}'';
    in
    {
      imports = [
        inputs.agenix.nixosModules.default
        self.modules.nixos.ssh
        self.modules.nixos.monitoring-agent
      ];
      age.secrets.borg.file = ../../secrets + "/borg-${name}.age";

      # Tailscale SSH can intercept port 22 before OpenSSH sees the forced command.
      services.openssh = {
        ports = [
          22
          2222
        ];
        openFirewall = false;
        extraConfig = lib.mkAfter ''
          Match LocalPort 2222
            AllowUsers ${
              lib.concatStringsSep " " (
                lib.mapAttrsToList (source: repo: "${repo.user}@${peers.${source}.address}") repos
              )
            }
          Match all
        '';
      };
      networking.firewall = {
        allowedTCPPorts = [ 22 ];
        interfaces.tailscale0.allowedTCPPorts = [ 2222 ];
      };
      services.borgbackup.repos = repos;
      services.borgmatic = {
        enable = true;
        settings = {
          repositories = lib.mapAttrsToList (label: other: {
            inherit label;
            path = "ssh://borg-${name}@${other.address}:2222/./.";
          }) destinations;
          ssh_command = lib.concatStringsSep " " [
            "${lib.getExe' pkgs.openssh "ssh"} -F /dev/null -i /etc/ssh/ssh_host_ed25519_key"
            "-o IdentitiesOnly=yes -o BatchMode=yes -o StrictHostKeyChecking=yes"
            "-o UserKnownHostsFile=${knownHosts} -o GlobalKnownHostsFile=/dev/null"
            "-o ConnectTimeout=15 -o ServerAliveInterval=30 -o ServerAliveCountMax=3"
          ];
          encryption_passcommand = "${lib.getExe' pkgs.coreutils "cat"} ${config.age.secrets.borg.path}";
          source_directories = peer.sources;
          sqlite_databases = lib.mapAttrsToList (db: path: {
            name = db;
            inherit path;
          }) peer.databases;
          exclude_patterns = peer.exclude ++ map (path: "${path}*") (lib.attrValues peer.databases);
          keep_daily = 7;
          keep_weekly = 4;
          keep_monthly = 6;
          compression = "lz4";
          retries = 1;
          retry_wait = 60;
          checks = [
            {
              name = "repository";
              frequency = "1 week";
            }
            {
              name = "archives";
              frequency = "1 month";
            }
          ];
        };
      };

      systemd = {
        timers.borgmatic.timerConfig.OnCalendar = [
          ""
          peer.schedule
        ];
        tmpfiles.rules = [ "d ${metrics} 0755 root root -" ];
        services =
          lib.mapAttrs' (
            source: repo:
            lib.nameValuePair "borgbackup-repo-${source}" {
              postStart = "chmod 0700 ${lib.escapeShellArg repo.path}";
              unitConfig = storage;
            }
          ) repos
          // {
            borgmatic = {
              unitConfig = storage;
              path = [ pkgs.borgbackup ];
              # SQLite would silently create an empty file for a mistyped path.
              preStart = lib.concatMapStrings (path: "test -s ${lib.escapeShellArg path}\n") (
                lib.attrValues peer.databases
              );
              postStart = ''
                echo "borgmatic_last_success_seconds $(date +%s)" > ${metrics}/backup.tmp
                mv ${metrics}/backup.tmp ${metrics}/backup.prom
              '';
            };
          };
      };
      services.prometheus.exporters.node.extraFlags = [ "--collector.textfile.directory=${metrics}" ];
      monitoring.alerts = {
        "backup-${name}-stale" = {
          title = "${config.networking.hostName} backup overdue";
          expr = "time() - ${success} > 129600 or absent(${success})";
          description = "No successful backup to all destinations in 36 hours. Check borgmatic.timer and borgmatic.service.";
        };
        "backup-${name}-failed" = {
          title = "${config.networking.hostName} backup failed";
          expr = ''systemd_unit_state{instance="${targetHost}:${toString exporters.systemd.port}",name="borgmatic.service",state="failed"} == 1'';
          description = "Check journalctl -u borgmatic.service for the affected repository and available quota.";
        };
      };
    };
in
{
  flake.modules.nixos = lib.mapAttrs' (
    name: peer: lib.nameValuePair "backup-${name}" (aspect name peer)
  ) peers;
}
