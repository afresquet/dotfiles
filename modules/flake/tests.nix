{
  inputs,
  self,
  lib,
  config,
  ...
}:
{
  perSystem =
    { pkgs, self', ... }:
    let
      test =
        name: inputs: script:
        pkgs.runCommand name
          {
            nativeBuildInputs = inputs;
          }
          ''
            export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.org
            export GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.org
            ${script}
            touch "$out"
          '';
      miniSystem = self.nixosConfigurations.Alvaros-Mac-mini.config;
      inherit (miniSystem) agents;
      inherit (self.nixosConfigurations.Home-Server.config) monitoring;
      miniHome = self.homeConfigurations."afresquet@Alvaros-Mac-mini".config;
      telegramAgents = miniHome.agents;
      alerts = lib.concatMap (
        host:
        lib.mapAttrsToList (name: a: {
          alert = lib.replaceStrings [ "-" ] [ "_" ] name;
          expr = "(${a.expr}) * 0 + 1";
          inherit (a) for;
        }) self.nixosConfigurations.${host}.config.monitoring.alerts
      ) ([ "Home-Server" ] ++ monitoring.hosts);
      json =
        name: value: pkgs.writeText name (builtins.unsafeDiscardStringContext (builtins.toJSON value));
    in
    {
      checks = {
        backups-tests =
          let
            pi = self.nixosConfigurations.Home-Server.config;
            dad = self.nixosConfigurations.Dad-Server.config;
            hosts = [
              dad
              pi
              miniSystem
            ];
            settings = host: host.services.borgmatic.settings;
            routes = host: map (r: r.label) (settings host).repositories;
            configFiles = lib.imap0 (i: host: json "borgmatic-${toString i}.yaml" (settings host)) hosts;
            restricted =
              host:
              lib.elem 2222 host.networking.firewall.interfaces.tailscale0.allowedTCPPorts
              && !(lib.elem 2222 host.networking.firewall.allowedTCPPorts)
              && lib.all (
                repo: !repo.allowSubRepos && repo.quota != null && lib.length repo.authorizedKeys == 1
              ) (lib.attrValues host.services.borgbackup.repos);
          in
          assert lib.all restricted hosts;
          assert routes dad == [ "mini" ];
          assert
            routes pi == [
              "dad"
              "mini"
            ];
          assert
            routes miniSystem == [
              "dad"
              "pi"
            ];
          assert dad.services.borgbackup.repos.pi.quota == "20G";
          assert dad.services.borgbackup.repos.mini.quota == "25G";
          assert
            miniSystem.services.borgbackup.repos.dad.authorizedKeys == [ config.meta.keys.dadServerHost ];
          assert
            miniSystem.systemd.services.borgbackup-repo-dad.unitConfig.RequiresMountsFor == [ "/mnt/hdd" ];
          assert (settings dad).source_directories == [ "/var/lib/home-assistant" ];
          assert miniSystem.services.gatus.settings.web.address == "127.0.0.1";
          assert !miniSystem.services.gatus.openFirewall;
          test "backups-tests" [ pkgs.borgmatic pkgs.borgbackup pkgs.jq pkgs.sqlite ] ''
            bash ${../../tests/backups.sh} ${lib.concatStringsSep " " configFiles}
          '';
        homekit-doorbell-tests =
          let
            dad = self.nixosConfigurations.Dad-Server.config;
            startup = dad.systemd.services.podman-home-assistant.serviceConfig.ExecStartPre;
          in
          assert !(lib.any (lib.hasInfix "core.config_entries") startup);
          assert !(dad.virtualisation.oci-containers.containers ? go2rtc);
          assert !(dad.systemd.user.services ? start-go2rtc);
          test "homekit-doorbell-tests" [ ] "true";
        dad-web-tests =
          let
            dad = self.nixosConfigurations.Dad-Server.config;
            docker = "docker.dad.afresquet.com";
            assistant = "home-assistant.dad.afresquet.com";
            pi = self.nixosConfigurations.Home-Server.config;
            dns = pi.virtualisation.oci-containers.containers.pihole.environment;
            cert = dad.security.acme.certs.${docker};
            renewal = dad.systemd.services."acme-order-renew-${docker}".serviceConfig;
            inherit (dad.services) cockpit caddy;
            inherit (dad.networking) firewall;
            user = dad.users.users.jorge;
            rtspClosed =
              rules:
              !(lib.elem 8554 rules.allowedTCPPorts)
              && !(lib.any (r: r.from <= 8554 && r.to >= 8554) rules.allowedTCPPortRanges);
            rules = import ../../secrets/agenix-rules.nix;
            proxy =
              name: address:
              let
                vhost = caddy.virtualHosts.${name};
              in
              vhost.useACMEHost == docker
              && lib.hasInfix "@outside not remote_ip 192.168.68.0/22 100.69.111.53 100.92.87.28 100.98.179.107\n" vhost.extraConfig
              && lib.hasInfix "respond @outside 403" vhost.extraConfig
              && lib.hasInfix "reverse_proxy ${address}" vhost.extraConfig;
          in
          assert dad.age.secrets.cloudflare-dns.file == ../../secrets/cloudflare-dns-dad.age;
          assert
            rules."cloudflare-dns-dad.age".publicKeys == [
              config.meta.keys.afresquet
              config.meta.keys.dadServerHost
            ];
          assert !(lib.elem config.meta.keys.dadServerHost rules."cloudflare-dns.age".publicKeys);
          assert cert.domain == docker && cert.extraDomainNames == [ assistant ];
          assert cert.dnsProvider == "cloudflare" && cert.environmentFile == null;
          assert !(renewal ? EnvironmentFile);
          assert lib.elem "CLOUDFLARE_DNS_API_TOKEN_FILE:${dad.age.secrets.cloudflare-dns.path}"
            renewal.LoadCredential;
          assert caddy.enable && proxy docker "127.0.0.1:9090" && proxy assistant "127.0.0.1:8123";
          assert lib.all (ip: lib.elem ip dad.home-assistant-container.trustedProxies) [
            "127.0.0.1"
            "100.64.0.0/10"
            "fd7a:115c:a1e0::/48"
          ];
          assert lib.elem 443 firewall.interfaces.enp3s0.allowedTCPPorts;
          assert lib.elem 443 firewall.interfaces.tailscale0.allowedTCPPorts;
          assert dns.FTLCONF_misc_dnsmasq_lines == "host-record=${docker},${assistant},100.89.124.110";
          assert !(lib.elem 443 firewall.allowedTCPPorts || cockpit.openFirewall);
          assert
            dad.systemd.sockets.cockpit.listenStreams == [
              ""
              "127.0.0.1:9090"
            ];
          assert cockpit.enable && lib.any (p: p.pname == "cockpit-podman") cockpit.plugins;
          assert lib.elem "https://${docker}" cockpit.allowed-origins && !cockpit.settings.WebService.LoginTo;
          assert user.isNormalUser && user.linger && user.autoSubUidGidRange;
          assert lib.elem "d /var/lib/home-assistant 0700 root root -" dad.systemd.tmpfiles.rules;
          assert !(lib.any (lib.hasPrefix "d /var/lib/home-assistant 0755 ") dad.systemd.tmpfiles.rules);
          assert lib.elem "--network=host"
            dad.virtualisation.oci-containers.containers.home-assistant.extraOptions;
          assert rtspClosed firewall && lib.all rtspClosed (lib.attrValues firewall.interfaces);
          assert user.openssh.authorizedKeys.keys == [ config.meta.keys.jorgeMacBook ];
          assert
            !(lib.elem config.meta.keys.jorgeMacBook
              dad.users.users.${dad.system.primaryUser}.openssh.authorizedKeys.keys
            );
          assert
            !dad.services.openssh.settings.PasswordAuthentication
            && !dad.services.openssh.settings.KbdInteractiveAuthentication;
          assert
            !(lib.any (g: lib.elem g user.extraGroups) [
              "wheel"
              "podman"
              "docker"
            ]);
          json "dad-web-tests" dad.system.build.toplevel.drvPath;
        ci-caches-tests =
          let
            inherit (self.lib.ciCaches) hosts config;
            aurora = "https://pkgs.aurorasilicon.org/nixos-aurora/cache";
            key = lib.removeSuffix "\n" (builtins.readFile (inputs.aurora + "/keys/cache.pub"));
          in
          assert lib.elem aurora hosts.Alvaros-Mac-mini;
          assert lib.hasInfix aurora config && lib.hasInfix key config;
          assert !(lib.hasInfix "attic." config || lib.hasInfix "fhs:" config);
          assert lib.all (
            urls: lib.elem "https://cache.nixos.org" urls && !(lib.any (lib.hasInfix "attic.") urls)
          ) (builtins.attrValues hosts);
          assert lib.all
            (
              host:
              let
                settings = self.nixosConfigurations.${host}.config.nix.settings;
              in
              !(lib.elem "https://nixos-raspberrypi.cachix.org" (
                (settings.substituters or [ ]) ++ (settings.extra-substituters or [ ])
              ))
              && !(lib.any (lib.hasPrefix "nixos-raspberrypi.cachix.org-1:") (
                (settings.trusted-public-keys or [ ]) ++ (settings.extra-trusted-public-keys or [ ])
              ))
            )
            [
              "Alvaro-Desktop"
              "Alvaro-Laptop"
            ];
          test "ci-caches-tests" [ pkgs.jq ] ''
            nix() {
              case "$3" in
                .#nixosConfigurations) echo '{"mini":"aarch64-linux"}' ;;
                .#homeConfigurations) echo '{"user@mini":"aarch64-linux"}' ;;
                .#lib.ciCaches.hosts) echo "$caches" ;;
                *) return 1 ;;
              esac
            }
            export -f nix
            export caches='{"mini":${builtins.toJSON hosts.Alvaros-Mac-mini}}'
            bash ${../../.github/scripts/build-matrix.sh} | jq -e '
              (.include | length) == 2 and
              all(.include[]; .runner == "ubuntu-24.04-arm" and .substituters == (env.caches | fromjson | .mini)) and
              ([.include[].kind] == ["nixos","home"])
            '
            if caches='{}' bash ${../../.github/scripts/build-matrix.sh} 2>err; then
              exit 1
            fi
            grep -Eq 'missing caches for (user@)?mini$' err
          '';
        jellyfin-https-tests =
          let
            pi = self.nixosConfigurations.Home-Server.config;
            inherit (config.meta) domain keys;
            host = "jellyfin.${domain}";
            magicHost = "alvaros-mac-mini.${config.meta.tailnet}";
            inherit (miniSystem.services.caddy) virtualHosts;
            inherit (miniSystem.networking) firewall;
            cert = miniSystem.security.acme.certs.${host};
            rules = import ../../secrets/agenix-rules.nix;
          in
          assert lib.elem 443 firewall.interfaces.tailscale0.allowedTCPPorts;
          assert !(lib.elem 443 firewall.allowedTCPPorts);
          assert lib.all (name: name == host || name == magicHost || lib.hasSuffix ":18081" name) (
            lib.attrNames virtualHosts
          );
          assert miniSystem.services.tailscale.permitCertUid == miniSystem.services.caddy.user;
          assert virtualHosts.${magicHost}.serverAliases == [ ];
          assert virtualHosts.${magicHost}.useACMEHost == null;
          assert !(miniSystem.security.acme.certs ? ${magicHost});
          assert lib.hasInfix "get_certificate tailscale" virtualHosts.${magicHost}.extraConfig;
          assert lib.hasSuffix "${virtualHosts.${host}.extraConfig}\n" virtualHosts.${magicHost}.extraConfig;
          assert virtualHosts.${host}.serverAliases == [ ];
          assert virtualHosts.${host}.useACMEHost == host;
          assert virtualHosts.${host}.extraConfig == "reverse_proxy 127.0.0.1:8096";
          assert cert.domain == host && cert.extraDomainNames == [ ];
          assert
            cert.dnsProvider == "cloudflare"
            && cert.environmentFile == miniSystem.age.secrets.cloudflare-dns.path;
          assert lib.elem keys.alvarosMacMiniHost rules."cloudflare-dns.age".publicKeys;
          assert pi.services.caddy.virtualHosts.${host}.useACMEHost == domain;
          assert pi.security.acme.certs.${domain}.domain == "*.${domain}";
          assert pi.security.acme.certs.${domain}.dnsProvider == "cloudflare";
          test "jellyfin-https-tests" [ ] "true";
        laptop-storage-tests =
          let
            laptop = self.nixosConfigurations.Alvaro-Laptop.config;
            inherit (laptop.disko.devices) disk;
            inherit (disk.system.content) partitions;
            swap = "/dev/disk/by-partuuid/b8abe1c7-d20b-4f9f-9700-aa577f900b34";
          in
          assert lib.attrNames disk == [ "system" ];
          assert disk.system.device == "/dev/disk/by-id/nvme-Patriot_M.2_P300_256GB_P300MDCB260810007620_1";
          assert partitions.ESP.size == "512M" && partitions.ESP.type == "EF00";
          assert partitions.swap.size == "34G" && partitions.swap.type == "8200";
          assert partitions.root.size == "100%";
          assert laptop.fileSystems."/boot".fsType == "vfat";
          assert laptop.fileSystems."/".fsType == "ext4";
          assert map (entry: entry.device) laptop.swapDevices == [ swap ];
          assert laptop.boot.resumeDevice == swap;
          json "laptop-storage-tests" (lib.mapAttrs (_: fs: fs.device) laptop.fileSystems);
        desktop-storage-tests =
          let
            desktop = self.nixosConfigurations.Alvaro-Desktop.config;
            inherit (desktop) fileSystems;
            inherit (desktop.disko) devices;
            data = fileSystems."/mnt/ssd";
            home = fileSystems."/home";
          in
          assert lib.attrNames devices.disk == [ "system" ];
          assert
            devices.disk.system.device == "/dev/disk/by-id/ata-Samsung_SSD_860_EVO_250GB_S4CJNF0N102688L";
          assert fileSystems."/".device == "/dev/disk/by-partuuid/ef716a07-109c-4525-9984-555281445a05";
          assert fileSystems."/boot".device == "/dev/disk/by-partuuid/2c70a204-5bbf-4140-9a2e-8316e622ae19";
          assert
            map (swap: swap.device) desktop.swapDevices
            == [ "/dev/disk/by-partuuid/1fc1cda5-5d4d-41aa-8035-99f90cc1fdda" ];
          assert data.device == "/dev/disk/by-uuid/efc34edf-9cd3-4111-8718-7435539db25f";
          assert !(lib.hasInfix data.device devices._destroy);
          assert !(lib.hasInfix "mkfs" devices.nodev."/mnt/ssd"._create);
          assert lib.hasInfix "mount -t ext4 \"${data.device}\"" (
            lib.head (lib.splitString "mount -t none" devices._mount)
          );
          assert lib.hasInfix "mount -t none \"/mnt${home.device}\"" devices._mount;
          assert home.device == "/mnt/ssd/home" && lib.elem "bind" home.options;
          assert lib.elem "/mnt/ssd" home.depends;
          assert !(lib.elem "nofail" (data.options ++ home.options));
          assert !(fileSystems ? "/nix" || fileSystems ? "/nix/store");
          json "desktop-storage-tests" (lib.mapAttrs (_: fs: fs.device) fileSystems);
        microcontrollers-tests =
          let
            eval = lib.evalModules {
              modules = [
                self.modules.nixos.microcontrollers
                {
                  options = {
                    environment.systemPackages = lib.mkOption { type = lib.types.listOf lib.types.package; };
                    users.users = lib.mkOption {
                      type = lib.types.attrsOf (
                        lib.types.submodule {
                          options.extraGroups = lib.mkOption { type = lib.types.listOf lib.types.str; };
                        }
                      );
                    };
                    services.udev.packages = lib.mkOption { type = lib.types.listOf lib.types.package; };
                  };
                  config = {
                    _module.args = { inherit pkgs; };
                    system.primaryUser = "test";
                  };
                }
              ];
            };
            rules = lib.findFirst (
              p: lib.getName p == "platformio-udev-rules"
            ) (throw "missing platformio-udev-rules") eval.config.services.udev.packages;
            hosts = [
              self.nixosConfigurations.Alvaro-Desktop.config
              self.nixosConfigurations.Alvaro-Laptop.config
            ];
            hasPkg = name: list: lib.any (p: lib.getName p == name) list;
          in
          assert lib.all (
            host:
            hasPkg "arduino-ide" host.environment.systemPackages
            && lib.elem "dialout" host.users.users.${host.system.primaryUser}.extraGroups
            && hasPkg "openocd" host.services.udev.packages
            && hasPkg "platformio-udev-rules" host.services.udev.packages
            && !(hasPkg "platformio-core" (host.services.udev.packages ++ host.environment.systemPackages))
          ) hosts;
          assert !(lib.hasInfix "platformio-core" (builtins.unsafeDiscardStringContext rules.drvPath));
          test "microcontrollers-tests" [ pkgs.diffutils ] ''
            test -f ${rules}/lib/udev/rules.d/99-platformio-udev.rules
            diff -u \
              ${pkgs.platformio-core.src}/platformio/assets/system/99-platformio-udev.rules \
              ${rules}/lib/udev/rules.d/99-platformio-udev.rules
            ! grep -q 'platformio-core' ${pkgs.closureInfo { rootPaths = [ rules ]; }}/store-paths
          '';
        mini-storage-tests =
          let
            inherit (miniSystem) fileSystems;
            pi = self.nixosConfigurations.Home-Server.config;
            piFirewall = pi.networking.firewall;
            miniFirewall = miniSystem.networking.firewall;
            git = miniSystem.services.soft-serve.settings;
            inherit (miniSystem.systemd) services;
            jobs = lib.listToAttrs (
              map (job: lib.nameValuePair job.job_name job.static_configs) monitoring.scrapeConfig.scrape_configs
            );
            layout = miniSystem.aurora.imageLayout;
            inherit (miniSystem) zramSwap;
            devices = lib.mapAttrs (_: fs: fs.device) fileSystems;
            pinnedMediaUsers = {
              aurral = 710;
              qbittorrent = 711;
              navidrome = 987;
              slskd = 401;
            };
          in
          assert zramSwap.enable && zramSwap.algorithm == "zstd" && zramSwap.memoryPercent == 50;
          assert lib.any (
            swap: swap.device == "/var/lib/swapfile" && swap.size == 8192 && swap.priority < zramSwap.priority
          ) miniSystem.swapDevices;
          assert
            devices == {
              "/" = "/dev/disk/by-uuid/${layout.rootUUID}";
              "/home" = devices."/";
              "/mnt/hdd" = "/dev/disk/by-uuid/672c0557-c9c4-4aa4-b6c0-4448f49e44f6";
              "/boot" = "/dev/disk/by-uuid/${layout.bootUUID}";
              "/boot/efi" = "/dev/disk/by-uuid/${layout.efiUUID}";
            };
          assert fileSystems."/boot".fsType == "ext4";
          assert !(pi.fileSystems ? "/mnt/hdd");
          assert fileSystems."/mnt/hdd".fsType == "ext4" && lib.elem "nofail" fileSystems."/mnt/hdd".options;
          assert miniSystem.users.groups.media.gid == 169;
          assert miniSystem.users.groups.atticd.gid == 975 && miniSystem.users.users.atticd.uid == 984;
          assert lib.all (
            name:
            let
              user = miniSystem.users.users.${name};
            in
            user.uid == pinnedMediaUsers.${name} && user.group == "media" && user.isSystemUser
          ) (lib.attrNames pinnedMediaUsers);
          assert lib.hasInfix "remote_ip 100.85.40.30"
            miniSystem.services.caddy.virtualHosts."http://torrent.${config.meta.domain}:18081".extraConfig;
          assert lib.all (name: services ? ${name} && !(pi.systemd.services ? ${name})) [
            "jellyfin"
            "qbittorrent"
            "sonarr"
            "radarr"
            "prowlarr"
            "bazarr"
            "seerr"
            "navidrome"
            "slskd"
            "aurral"
            "atticd"
            "soft-serve"
            "git-server-backup"
            "wg"
          ];
          assert lib.all (name: lib.elem "mnt-hdd.mount" services.${name}.requires) [
            "jellyfin"
            "qbittorrent"
            "sonarr"
            "radarr"
            "navidrome"
            "slskd"
          ];
          assert lib.all
            (name: lib.any (lib.hasPrefix "/mnt/hdd") services.${name}.unitConfig.RequiresMountsFor)
            [
              "nixflix-setup-dirs"
              "bazarr"
              "aurral"
              "atticd"
              "git-server-backup"
            ];
          assert !miniSystem.services.nscd.enable;
          assert lib.all (name: services.${name}.vpnConfinement.enable) [
            "qbittorrent"
            "slskd"
          ];
          assert pi.services.homepage-dashboard.enable && !miniSystem.services.homepage-dashboard.enable;
          assert pi.dashboard.services.qbittorrent.widget.url == "https://torrent.${config.meta.domain}";
          assert lib.all (name: !(pi.systemd.sockets ? ${name}) && !(pi.systemd.services ? ${name})) [
            "git-forward"
            "navidrome-forward"
            "jellyfin-forward"
          ];
          assert lib.all
            (
              port:
              !(lib.elem port piFirewall.allowedTCPPorts)
              && !(lib.elem port piFirewall.interfaces.tailscale0.allowedTCPPorts)
            )
            [
              23231
              4533
              8096
            ];
          assert git.name == miniSystem.networking.hostName;
          assert git.ssh.public_url == "ssh://alvaros-mac-mini:23231" && git.ssh.listen_addr == ":23231";
          assert lib.elem 23231 miniFirewall.interfaces.tailscale0.allowedTCPPorts;
          assert !(lib.elem 23231 miniFirewall.allowedTCPPorts);
          assert lib.all (port: lib.elem port miniFirewall.allowedTCPPorts) [
            4533
            8096
          ];
          assert lib.all
            (name: pi.reverseProxy.services.${name}.upstream == "${config.meta.macMiniAddress}:18081")
            [
              "jellyfin"
              "attic"
              "qbittorrent"
              "slskd"
              "radarr"
              "navidrome"
              "music-assistant"
            ];
          assert !(lib.elem 18081 miniSystem.networking.firewall.allowedTCPPorts);
          assert lib.elem 18081 miniSystem.networking.firewall.interfaces.tailscale0.allowedTCPPorts;
          assert (builtins.head jobs.wireguard).targets == [ "${miniSystem.monitoring.targetHost}:19586" ];
          assert lib.hasSuffix
            "TCP4-LISTEN:19586,bind=${config.meta.macMiniAddress},range=${config.meta.piAddress}/32,reuseaddr,fork TCP4:${miniSystem.vpn.address}:9586"
            services.wireguard-metrics-forward.serviceConfig.ExecStart;
          assert lib.elem 19586 miniSystem.networking.firewall.interfaces.tailscale0.allowedTCPPorts;
          assert !(lib.elem 19586 miniSystem.networking.firewall.allowedTCPPorts);
          assert (builtins.head jobs.qbittorrent).targets == [ "${miniSystem.monitoring.targetHost}:17871" ];
          json "mini-storage-tests" devices;
        music-assistant-tests =
          let
            pi = self.nixosConfigurations.Home-Server.config;
            container = miniSystem.virtualisation.oci-containers.containers.music-assistant;
            inherit (miniSystem.networking) firewall;
            lan = firewall.interfaces.end0;
            host = "music-assistant.${config.meta.domain}";
          in
          assert miniSystem.systemd.services ? podman-music-assistant;
          assert !(pi.systemd.services ? podman-music-assistant);
          assert pi.systemd.services ? podman-home-assistant;
          assert container.volumes == [ "/var/lib/music-assistant:/data" ];
          assert lib.elem "--network=host" container.extraOptions;
          assert lib.elem 5353 lan.allowedUDPPorts && !(lib.elem 5353 firewall.allowedUDPPorts);
          assert lib.all
            (
              port:
              lib.elem port lan.allowedTCPPorts
              && !(lib.elem port firewall.allowedTCPPorts)
              && !(lib.elem port firewall.interfaces.tailscale0.allowedTCPPorts)
              && !(lib.elem port pi.networking.firewall.allowedTCPPorts)
            )
            [
              8095
              8097
              5000
              7000
            ];
          assert lib.any (range: range.from == 32768 && range.to == 65535) lan.allowedUDPPortRanges;
          assert miniSystem.reverseProxy.services.music-assistant.upstream == "127.0.0.1:8095";
          assert lib.hasInfix "reverse_proxy 127.0.0.1:8095"
            miniSystem.services.caddy.virtualHosts."http://${host}:18081".extraConfig;
          assert pi.dashboard.services.music-assistant.href == "https://${host}/";
          test "music-assistant-tests" [ ] "";
        assist-tests =
          let
            inherit (miniSystem.networking) firewall;
            inherit (miniSystem.services) wyoming;
            inherit (miniSystem.systemd) services;
            check =
              name: port:
              let
                server = wyoming.${name}.servers.assist;
                forward = services."assist-${name}-forward";
                address = "127.0.0.1:${toString port}";
              in
              server.enable
              && !server.zeroconf.enable
              && server.uri == "tcp://${address}"
              && lib.elem port firewall.interfaces.tailscale0.allowedTCPPorts
              && !(lib.elem port firewall.allowedTCPPorts)
              && lib.hasSuffix "TCP4-LISTEN:${toString port},bind=${config.meta.macMiniAddress},range=${config.meta.piAddress}/32,reuseaddr,fork TCP4:${address}" forward.serviceConfig.ExecStart
              && !(self.nixosConfigurations.Home-Server.config.systemd.services ? "wyoming-${name}-assist");
          in
          assert check "piper" 10200 && check "faster-whisper" 10300;
          assert wyoming.piper.servers.assist.voice == "en_US-lessac-medium";
          assert wyoming.faster-whisper.servers.assist.model == "small.en";
          assert wyoming.faster-whisper.servers.assist.language == "en";
          test "assist-tests" [ ] "";
        bazarr-whisper-tests =
          let
            inherit (miniSystem.services.bazarr) settings package;
            container = miniSystem.virtualisation.oci-containers.containers.bazarr-whisper;
            source = pkgs.applyPatches {
              inherit (package) src patches;
            };
          in
          assert settings.general.use_whisper_fallback && settings.general.use_whisper_fallback_series;
          assert !settings.general.use_whisper_fallback_on_import;
          assert lib.last settings.general.enabled_providers == "whisperai";
          assert !settings.whisperai.pass_video_name;
          assert lib.elem "whisperai" settings.subsync.checker.blacklisted_providers;
          assert settings.whisperai.endpoint == "http://127.0.0.1:9000";
          assert container.ports == [ "127.0.0.1:9000:9000" ];
          assert !(lib.elem 9000 miniSystem.networking.firewall.allowedTCPPorts);
          assert container.volumes == [ "bazarr-whisper-cache:/root/.cache" ];
          assert lib.elem "--cpus=4" container.extraOptions && lib.elem "--memory=3g" container.extraOptions;
          assert !(self.nixosConfigurations.Home-Server.config.systemd.services ? podman-bazarr-whisper);
          test "bazarr-whisper-tests" [ pkgs.python3 ] ''
            cd ${source}/custom_libs/subliminal_patch
            python -B ${../../tests/bazarr_whisper.py}
          '';
        mini-services-tests =
          let
            system = miniSystem;
            inherit (system.nixflix.jellyfin) encoding;
            inherit (system.nixflix.jellyfin.system) trickplayOptions;
            home = miniHome;
            inherit (system.networking) firewall;
            inherit (home.systemd.user) services timers;
            broker = system.systemd.services.data-brokers;
            bridge = system.systemd.services.protonmail-bridge;
            timer = system.systemd.timers.data-brokers;
            inherit (config.meta) ports;
          in
          assert lib.all
            (group: lib.elem group system.systemd.services.jellyfin.serviceConfig.SupplementaryGroups)
            [
              "video"
              "render"
            ];
          assert system.nixflix.navidrome.settings.TranscodingCacheSize == "512MB";
          assert encoding.hardwareAccelerationType == "vaapi";
          assert encoding.vaapiDevice == "/dev/dri/renderD128";
          assert
            encoding.hardwareDecodingCodecs == [
              "h264"
              "hevc"
            ];
          assert !encoding.enableHardwareEncoding && !encoding.allowHevcEncoding;
          assert !encoding.enableDecodingColorDepth10Hevc && !encoding.enableDecodingColorDepth10Vp9;
          assert !encoding.allowAv1Encoding && !encoding.enableTonemapping && !encoding.enableVppTonemapping;
          assert trickplayOptions.enableHwAcceleration && !trickplayOptions.enableHwEncoding;
          assert
            system.nixflix.jellyfin.package.drvPath
            != self.nixosConfigurations.Alvaros-Mac-mini.pkgs.jellyfin.drvPath;
          assert lib.all (
            port:
            !(lib.elem port firewall.interfaces.tailscale0.allowedTCPPorts)
            && !(lib.elem port firewall.allowedTCPPorts)
          ) (lib.attrValues ports);
          assert lib.all (name: !(builtins.hasAttr name system.systemd.services)) [
            "prometheus"
            "loki"
            "grafana"
          ];
          assert !(system.age.secrets ? home-assistant-llat);
          assert !(system.age.secrets ? grafana-password);
          assert
            services.livesync.Unit.ConditionPathIsDirectory == [
              "${home.home.homeDirectory}/Obsidian/Alvaro/.obsidian"
              "${home.xdg.dataHome}/livesync/db"
            ];
          assert
            services.livesync.Unit.ConditionFileNotEmpty == "${home.xdg.dataHome}/livesync/settings.json";
          assert
            !(
              services ? data-brokers || timers ? data-brokers || system.systemd.user.services ? protonmail-bridge
            );
          assert system.users.users.data-brokers.homeMode == "0700";
          assert system.users.users.data-brokers.isSystemUser;
          assert system.age.secrets.data-brokers.owner == "root";
          assert system.age.secrets.data-brokers-telegram.owner == "root";
          assert lib.all
            (
              s:
              s.serviceConfig.User == "data-brokers"
              && s.serviceConfig.ProtectHome
              && s.serviceConfig.NoNewPrivileges
              && s.serviceConfig.ProtectSystem == "strict"
              && s.serviceConfig.ReadWritePaths == [ "/var/lib/data-brokers" ]
            )
            [
              broker
              bridge
            ];
          assert !(bridge.unitConfig ? ConditionPathExists);
          assert bridge.unitConfig.ConditionFileNotEmpty == "/var/lib/data-brokers/.password-store/.gpg-id";
          assert lib.elem "data-brokers-firewall.service" bridge.requires;
          assert
            broker.serviceConfig.LoadCredential == [
              "brokers:/run/agenix/data-brokers"
              "telegram:/run/agenix/data-brokers-telegram"
            ];
          assert !(broker.unitConfig ? ConditionPathExists);
          assert
            broker.unitConfig.ConditionFileNotEmpty == [
              "/var/lib/data-brokers/.fuck_data_brokers/state.json"
              "/var/lib/data-brokers/.fuck_data_brokers/mail.json"
              "/var/lib/data-brokers/.fuck_data_brokers/cert.pem"
            ];
          assert timer.timerConfig.OnUnitInactiveSec == "15min";
          assert timer.timerConfig.OnActiveSec == "15min";
          assert timer.wantedBy == [ "timers.target" ];
          assert !(timer.unitConfig ? ConditionPathExists);
          assert !(services.livesync.Unit ? ConditionPathExists);
          assert !(services.telegram.Unit ? ConditionPathExists);
          assert services.telegram.Unit.ConditionFileNotEmpty == "/run/agenix/agent-telegram";
          assert broker.requisite == [ "protonmail-bridge.service" ];
          assert system.systemd.services.github-agent.serviceConfig.ProtectHome;
          assert builtins.readFileType ../../.gitmodules == "regular";
          assert lib.all (input: lib.elem input.outPath system.system.extraDependencies) [
            inputs.agenix
            inputs.rex
            inputs.microvm
            inputs.iets.inputs.nixpkgs
            inputs.stylix.inputs.base16.inputs.fromYaml
          ];
          assert
            system.systemd.services.github-agent.unitConfig.ConditionFileNotEmpty == [
              "/run/agenix/github-agent"
              "/run/agenix/github-webhook"
            ];
          assert
            let
              funnel = system.systemd.services.github-agent-funnel;
            in
            lib.elem "multi-user.target" funnel.wantedBy
            &&
              funnel.unitConfig.ConditionFileNotEmpty
              == system.systemd.services.github-agent.unitConfig.ConditionFileNotEmpty
            && lib.elem "github-agent.service" funnel.partOf
            && lib.all (unit: lib.elem unit funnel.requires && lib.elem unit funnel.after) [
              "github-agent.service"
              "tailscaled.service"
            ]
            &&
              funnel.serviceConfig.ExecStartPre
              == "${lib.getExe system.services.tailscale.package} wait --timeout=30s"
            && lib.hasSuffix "--https=8443 --set-path=/github-webhook http://127.0.0.1:9871" funnel.serviceConfig.ExecStart;
          assert services.telegram.Install.WantedBy == [ "default.target" ];
          json "mini-services-tests" [
            system.system.build.toplevel.drvPath
            home.home.activationPackage.drvPath
          ];
        mac-mini-tests =
          let
            mini = self.nixosConfigurations.Alvaros-Mac-mini.config;
            dad = self.nixosConfigurations.Dad-Server.config;
            pi = self.nixosConfigurations.Home-Server.config;
            rules = import ../../secrets/agenix-rules.nix;
            secretFiles = host: lib.mapAttrsToList (_: secret: baseNameOf secret.file) host.age.secrets;
            piFiles = secretFiles pi;
            piOnly = lib.subtractLists (secretFiles mini) piFiles;
            miniOnly = lib.subtractLists piFiles (secretFiles mini);
            caches = settings: (settings.substituters or [ ]) ++ (settings.extra-substituters or [ ]);
            trusted =
              settings: (settings.trusted-public-keys or [ ]) ++ (settings.extra-trusted-public-keys or [ ]);
            owner = mini.users.users.${mini.system.primaryUser};
            home = self.homeConfigurations."afresquet@Alvaros-Mac-mini".config;
          in
          assert mini.nixpkgs.hostPlatform.system == "aarch64-linux";
          assert lib.all (file: lib.elem config.meta.keys.homeServerHost rules.${file}.publicKeys) piFiles;
          assert lib.all (
            file:
            let
              inherit (rules.${file}) publicKeys;
              inherit (config.meta) keys;
            in
            lib.elem keys.afresquet publicKeys
            && !(lib.elem keys.alvarosMacMini publicKeys)
            && !(lib.elem keys.alvarosMacMiniHost publicKeys)
          ) piOnly;
          assert lib.all (
            file:
            let
              inherit (rules.${file}) publicKeys;
              inherit (config.meta) keys;
            in
            lib.elem keys.afresquet publicKeys
            && lib.elem keys.alvarosMacMiniHost publicKeys
            && !(lib.elem keys.homeServer publicKeys)
            && !(lib.elem keys.homeServerHost publicKeys)
          ) miniOnly;
          assert lib.all (c: c.pkgs.stdenv.hostPlatform.isLinux) (
            builtins.attrValues self.nixosConfigurations ++ builtins.attrValues self.homeConfigurations
          );
          assert lib.elem "https://attic.${config.meta.domain}/fhs" mini.nix.settings.extra-substituters;
          assert lib.any (lib.hasPrefix "fhs:") mini.nix.settings.extra-trusted-public-keys;
          assert mini.nix.settings.secret-key-files == [ "/etc/nix/signing-key.sec" ];
          assert lib.elem "https://nixos-raspberrypi.cachix.org" (caches mini.nix.settings);
          assert lib.any (lib.hasPrefix "nixos-raspberrypi.cachix.org-1:") (trusted mini.nix.settings);
          assert lib.elem "alvaros-mac-mini-1:giqVho0+L/l5+xMGZSyys7ntJxXAD+ga/zH/kELChBY=" (
            trusted pi.nix.settings
          );
          assert (pi.nix.settings.secret-key-files or [ ]) == [ ];
          assert pi.nix.settings.require-sigs or true;
          assert pi.nix.settings.trusted-users == [ "root" ];
          assert (pi.nix.settings.extra-trusted-users or [ ]) == [ ];
          assert !(lib.hasInfix "alvaros-mac-mini-1:" self.lib.ciCaches.config);
          assert lib.all
            (
              host:
              lib.elem "https://afresquet-dotfiles.cachix.org" (caches host.nix.settings)
              && lib.any (lib.hasPrefix "afresquet-dotfiles.cachix.org-1:") (trusted host.nix.settings)
              && host.services.tailscale.enable
              && host.services.tailscale.openFirewall
              && host.services.prometheus.exporters.node.enable
              && host.services.alloy.enable
            )
            [
              mini
              pi
              dad
            ];
          assert pi.monitoring.serverHost == "127.0.0.1";
          assert dad.monitoring.serverHost == pi.monitoring.targetHost;
          assert mini.monitoring.serverHost == pi.monitoring.targetHost;
          assert mini.aurora.desktop == "minimal" && !mini.aurora.firstboot.passwordHooks;
          assert mini.fileSystems."/".fsType == "btrfs";
          assert mini.fileSystems."/boot/efi".fsType == "vfat";
          assert owner.uid == 1000 && lib.elem "wheel" owner.extraGroups;
          assert home.home.username == mini.system.primaryUser;
          assert home.home.homeDirectory == owner.home;
          assert lib.elem config.meta.keys.alvaroDesktop owner.openssh.authorizedKeys.keys;
          assert lib.elem "multi-user.target" mini.systemd.services.sshd.wantedBy;
          assert lib.elem 22 mini.networking.firewall.allowedTCPPorts;
          assert !mini.services.openssh.settings.PasswordAuthentication;
          assert mini.services.tailscale.enable && mini.services.tailscale.openFirewall;
          assert mini.services.tailscale.authKeyFile == null;
          assert mini.services.tailscale.extraUpFlags == [ ];
          assert mini.services.tailscale.extraSetFlags == [ "--operator=${mini.system.primaryUser}" ];
          assert !(mini.age.secrets ? tailscale-auth);
          assert !mini.services.avahi.enable;
          assert lib.elem "--ssh" pi.services.tailscale.extraSetFlags;
          assert pi.services.tailscale.authKeyFile == pi.age.secrets.tailscale-auth.path;
          assert lib.all
            (
              host:
              let
                cfg = host.system.autoUpgrade;
                gate = host.systemd.services.nixos-upgrade.serviceConfig.ExecCondition;
              in
              cfg.enable
              && cfg.allowReboot
              && cfg.operation == "switch"
              && cfg.dates == "02..05:00"
              && cfg.rebootWindow.lower == "02:00"
              && cfg.rebootWindow.upper == "06:00"
              && lib.hasInfix "/run/current-system/etc/dotfiles-lock" gate
            )
            [
              mini
              pi
              dad
            ];
          assert mini.system.autoUpgrade.flake == "${config.meta.repo}#Alvaros-Mac-mini";
          assert home.autoUpgrade.configuration == "afresquet@Alvaros-Mac-mini";
          assert home.systemd.user.services.home-manager-auto-upgrade.Service ? ExecCondition;
          assert home.systemd.user.timers.home-manager-auto-upgrade.Timer.Persistent;
          assert lib.elem dad.monitoring.serverHost dad.networking.hosts.${config.meta.piAddress};
          test "mac-mini-tests" [ ] "";
        livesync-tests =
          let
            service = miniHome.systemd.user.services.livesync;
            state = "${miniHome.xdg.dataHome}/livesync";
            vault = "${miniHome.home.homeDirectory}/Obsidian/Alvaro";
          in
          assert
            service.Unit.ConditionPathIsDirectory == [
              "${vault}/.obsidian"
              "${state}/db"
            ];
          assert service.Unit.ConditionFileNotEmpty == "${state}/settings.json";
          assert service.Service.UMask == "0077" && service.Service.Restart == "always";
          assert lib.hasSuffix " ${state}/db --vault ${vault} --settings ${state}/settings.json daemon" (
            builtins.head service.Service.ExecStart
          );
          test "livesync-tests" [ ] "";
        furbo-tests =
          let
            pi = self.nixosConfigurations.Home-Server.config;
            unit = pi.systemd.user.services.furbo;
          in
          assert unit.unitConfig.ConditionUser == pi.system.primaryUser;
          assert pi.users.users.${pi.system.primaryUser}.linger;
          assert
            unit.unitConfig.ConditionPathExists == [
              "/run/agenix/furbo-bridge"
              "%h/.local/share/ha-furbo/data/furbo_session.json"
            ];
          test "furbo-tests" [ pkgs.python3 pkgs.bash pkgs.coreutils ] ''
            cd ${../homelab/furbo}
            PYTHONPATH=$PWD/bridge python -B ${../../tests/furbo.py}
          '';
        home-assistant-tests =
          let
            pi = self.nixosConfigurations.Home-Server.config;
            ha = pi.virtualisation.oci-containers.containers.home-assistant;
            inherit (pi.networking) firewall;
          in
          assert !(pi.systemd.timers ? home-assistant-sync);
          assert !(pi.systemd.services ? home-assistant-hacs-install);
          assert !(lib.any (lib.hasInfix "/dotfiles/") ha.volumes);
          assert lib.elem "--network=host" ha.extraOptions;
          assert lib.elem 1400 firewall.interfaces.end0.allowedTCPPorts;
          assert !(lib.elem 1400 firewall.allowedTCPPorts);
          assert !(lib.any (range: range.from <= 1400 && range.to >= 1400) firewall.allowedTCPPortRanges);
          assert pi.home-assistant-container.packages ? homekit;
          assert pi.home-assistant-container.packages ? electricity;
          assert pi.home-assistant-container.packages ? indoor_camera;
          assert lib.elem "/run/home-assistant/indoor-camera.json:/config/indoor-camera.json:ro" ha.volumes;
          assert lib.any (lib.hasSuffix ":/config/energy-costs.yaml:ro") ha.volumes;
          assert lib.any (lib.hasSuffix ":/config/custom_templates/energy.jinja:ro") ha.volumes;
          test "home-assistant-tests"
            [
              (pkgs.python3.withPackages (ps: [
                ps.pyyaml
                ps.jinja2
              ]))
            ]
            ''
              cd ${../hosts/home-server/home-assistant}
              python -B ${../../tests/home_assistant.py}
            '';
        codex-tests =
          assert miniHome.programs.codex.settings.approvals_reviewer == "auto_review";
          test "codex-tests" [ ] "";
        github-agent-tests =
          let
            inherit (miniSystem.githubAgent) allowedDomains;
            limits = miniSystem.systemd.services.github-agent.serviceConfig;
            watch = lib.findFirst (
              p: lib.getName p == "github-agent-watch"
            ) null miniSystem.environment.systemPackages;
            script = pkgs.writeText "github-agent-watch" (builtins.unsafeDiscardStringContext watch.text);
          in
          assert limits.MemoryHigh == "5G" && limits.MemoryMax == "6G" && limits.MemorySwapMax == "4G";
          assert lib.elem "api.flakehub.com" allowedDomains;
          assert lib.elem "flake-archives.flakehub.com" allowedDomains;
          assert !lib.elem "*.flakehub.com" allowedDomains;
          test "github-agent-tests" [ pkgs.python3 pkgs.python3Packages.flake8 pkgs.git ] ''
            (
              export PATH="$PWD:$PATH"
              ln -s ${pkgs.writeShellScript "mock-sudo" ''
                printf '%s\n' "$@"
                exit 42
              ''} sudo
              id() { echo "$viewer"; }
              export -f id
              viewer=owner bash ${script} 'o/r#4' >args && exit 1 || test "$?" = 42
              diff -u <(printf '%s\n' -u agent -- ${script} 'o/r#4') args
              viewer=agent bash ${script} 2>err && exit 1 || test "$?" = 1
              grep -Fx 'no transcript yet' err
            )
            ${lib.optionalString pkgs.stdenv.hostPlatform.isLinux ''
              export SOCKET_GUARD=${
                pkgs.runCommandCC "test-socket-guard" { } ''
                  $CC -O2 -Wall -Wextra -Werror ${../ai/agents/socket-guard.c} -o "$out"
                ''
              }
            ''}
            ln -s ${../ai/agents/sessions.py} agent_sessions.py
            export PYTHONPATH="$PWD:${../ai/github-agent}"
            flake8 -j1 --ignore E501 ${../ai/github-agent}/*.py agent_sessions.py
            export AGENT_REGISTRY=${
              json "providers.json" {
                github = lib.attrNames agents;
                telegram = lib.mapAttrs (_: a: a.telegram.channel) telegramAgents;
              }
            }
            python -B ${../../tests/github_agent_test.py}
          '';
        telegram-bridge-tests = test "telegram-bridge-tests" [ pkgs.python3 pkgs.python3Packages.flake8 ] ''
          ln -s ${../ai/agents/sessions.py} agent_sessions.py
          export PYTHONPATH="$PWD:${../ai/agents}"
          flake8 -j1 --ignore E501 ${../ai/agents/telegram_bridge.py}
          python -B ${../../tests/telegram_test.py}
        '';
        sandbox-tests = test "sandbox-tests" [ pkgs.gnutar ] ''
          bash ${../../tests/sandbox.sh} ${../dev/sandbox.sh}
        '';
        dotfiles-sync-tests = test "dotfiles-sync-tests" [ pkgs.git ] ''
          bash ${../../tests/sync.sh} ${../nix/dotfiles-sync.sh}
        '';
        backup-tests = test "backup-tests" [ pkgs.git pkgs.sqlite pkgs.rsync ] ''
          bash ${../../tests/backup.sh} ${../homelab/git-server-backup.sh}
        '';
        upgrade-pending-tests = test "upgrade-pending-tests" [ ] ''
          bash ${../../tests/upgrade.sh} ${lib.getExe self'.packages.upgrade-pending}
        '';
        taildrop-tests =
          let
            laptop = self.nixosConfigurations.Alvaro-Laptop.config;
            desktop = self.nixosConfigurations.Alvaro-Desktop.config;
            pi = self.nixosConfigurations.Home-Server.config;
            laptopHome = self.homeConfigurations."afresquet@Alvaro-Laptop".config;
            desktopHome = self.homeConfigurations."afresquet@Alvaro-Desktop".config;
            piHome = self.homeConfigurations."pi@Home-Server".config;
          in
          assert lib.elem "--operator=afresquet" laptop.services.tailscale.extraUpFlags;
          assert lib.elem "--operator=afresquet" laptop.services.tailscale.extraSetFlags;
          assert laptop.services.tailscale.useRoutingFeatures == "client";
          assert laptop.networking.firewall.checkReversePath == "loose";
          assert laptop.systemd.services.tailscaled-set.serviceConfig.RemainAfterExit;
          assert lib.elem "--operator=afresquet" desktop.services.tailscale.extraUpFlags;
          assert lib.elem "--operator=afresquet" desktop.services.tailscale.extraSetFlags;
          assert desktop.services.tailscale.useRoutingFeatures == "client";
          assert desktop.networking.firewall.checkReversePath == "loose";
          assert desktop.systemd.services.tailscaled-set.serviceConfig.RemainAfterExit;
          assert lib.elem "--operator=pi" pi.services.tailscale.extraUpFlags;
          assert lib.elem "--operator=pi" pi.services.tailscale.extraSetFlags;
          assert pi.systemd.services.tailscaled-set.serviceConfig.RemainAfterExit;
          assert laptopHome.taildrop.openLinks && laptopHome.taildrop.notify;
          assert
            laptopHome.systemd.user.services.taildrop-receive.Install.WantedBy
            == [ "graphical-session.target" ];
          assert
            laptopHome.systemd.user.services.tailscale-systray.Install.WantedBy
            == [ "graphical-session.target" ];
          assert lib.hasSuffix "/bin/tailscale systray" (
            builtins.head laptopHome.systemd.user.services.tailscale-systray.Service.ExecStart
          );
          assert desktopHome.taildrop.openLinks && desktopHome.taildrop.notify;
          assert
            desktopHome.systemd.user.services.taildrop-receive.Install.WantedBy
            == [ "graphical-session.target" ];
          assert
            desktopHome.systemd.user.services.tailscale-systray.Install.WantedBy
            == [ "graphical-session.target" ];
          assert !piHome.taildrop.openLinks && !piHome.taildrop.notify;
          assert piHome.systemd.user.services.taildrop-receive.Install.WantedBy == [ "default.target" ];
          assert !(piHome.systemd.user.services ? tailscale-systray);
          assert !(miniHome.systemd.user.services ? tailscale-systray);
          test "taildrop-tests" [ ] ''
            bash ${../../tests/taildrop.sh} ${../system/taildrop-receive.sh}
          '';
        swayosd-tests =
          let
            desktopHomes = [
              self.homeConfigurations."afresquet@Alvaro-Laptop".config
              self.homeConfigurations."afresquet@Alvaro-Desktop".config
            ];
          in
          assert lib.all (
            home:
            let
              unit = home.systemd.user.services.swayosd.Unit;
            in
            lib.elem "graphical-session.target" unit.PartOf
            && lib.elem "pipewire-pulse.service" unit.PartOf
            && lib.elem "graphical-session.target" unit.After
            && lib.elem "pipewire-pulse.service" unit.After
          ) desktopHomes;
          test "swayosd-tests" [ ] "";
        dashboard-tests =
          let
            pi = self.nixosConfigurations.Home-Server.config;
            inherit (pi.services.homepage-dashboard) widgets settings customCSS;
            mini = (lib.elemAt widgets 1).glances;
            command = pi.systemd.services.homepage-mini-stats.serviceConfig.ExecStart;
          in
          assert
            map lib.attrNames widgets == [
              [ "resources" ]
              [ "glances" ]
              [ "datetime" ]
            ];
          assert settings.headerStyle == "boxed";
          assert lib.hasInfix "grid-template-columns: 1fr;" customCSS;
          assert (lib.head widgets).resources.label == "Raspberry Pi";
          assert lib.all (name: lib.hasInfix ''content: "${name} "'' customCSS) [
            "RAM"
            "Root"
            "HDD"
          ];
          assert mini.label == "Mac mini" && mini.cpu && mini.mem && mini.version == 4;
          assert
            mini.disk == [
              "/"
              "/mnt/hdd"
            ];
          assert mini.url == "http://127.0.0.1:61208";
          assert lib.hasSuffix
            " 61208 https://${pi.reverseProxy.services.prometheus.host} ${miniSystem.monitoring.targetHost}:${toString miniSystem.monitoring.exporters.node.port}"
            command;
          assert !(pi.dashboard.services ? mac-mini);
          test "dashboard-tests" [ pkgs.python3 ] ''
            python3 - <<'PY'
            import io
            import json
            import runpy
            from unittest.mock import patch

            snapshot = runpy.run_path("${../homelab/mini-stats.py}")["snapshot"]
            rows = [{"metric": {}, "value": [0, "25"]}]
            for name, value in [("load15", 1), ("memory_MemTotal_bytes", 8), ("memory_MemAvailable_bytes", 2)]:
                rows.append({"metric": {"__name__": "node_" + name}, "value": [0, str(value)]})
            for path in ["/", "/mnt/hdd"]:
                for name, value in [("size", 100), ("avail", 50)]:
                    metric = {"__name__": f"node_filesystem_{name}_bytes", "mountpoint": path}
                    rows.append({"metric": metric, "value": [0, str(value)]})
                response = io.StringIO(json.dumps({"data": {"result": rows}}))
                with patch("urllib.request.urlopen", return_value=response):
                    stats = snapshot("http://prometheus", "mini:9100")
                assert stats["/api/4/cpu"]["total"] == 25
                assert stats["/api/4/load"]["min15"] == 1
                assert stats["/api/4/mem"]["percent"] == 75
                disks = stats["/api/4/fs"]
                assert [disk["mnt_point"] for disk in disks] == (["/"] if path == "/" else ["/", "/mnt/hdd"])
                assert disks[-1]["percent"] == 50
            rows = [row for row in rows if row["metric"].get("mountpoint") != "/"]
            response = io.StringIO(json.dumps({"data": {"result": rows}}))
            with patch("urllib.request.urlopen", return_value=response):
                assert snapshot("http://prometheus", "mini:9100")["/api/4/fs"] == []
            PY
          '';
        monitoring-tests =
          let
            system = self.nixosConfigurations.Home-Server.config;
            inherit (system.networking) firewall;
            inherit (config.meta) ports;
            quiet =
              (self.nixosConfigurations.Home-Server.extendModules {
                modules = [ { services.grafana.settings.unified_alerting.enabled = lib.mkForce false; } ];
              }).config;
          in
          assert lib.elem ports.loki firewall.interfaces.tailscale0.allowedTCPPorts;
          assert lib.all (port: !(lib.elem port firewall.allowedTCPPorts)) (lib.attrValues ports);
          assert lib.all (port: !(lib.elem port firewall.interfaces.tailscale0.allowedTCPPorts)) [
            ports.grafana
            ports.prometheus
          ];
          assert system.services.prometheus.listenAddress == "127.0.0.1";
          assert
            system.services.grafana.settings.server.http_port != system.services.homepage-dashboard.listenPort;
          assert system.age.secrets.home-assistant-llat.owner == "prometheus";
          assert system.age.secrets.grafana-password.owner == system.system.primaryUser;
          assert system.age.secrets.grafana-telegram.file == system.agentTelegram.secretFile;
          assert
            monitoring.hosts == [
              "Dad-Server"
              "Alvaros-Mac-mini"
            ];
          assert monitoring.dashboards ? samsung-tv;
          assert lib.all
            (name: system.reverseProxy.services.${name}.upstream == "127.0.0.1:${toString ports.${name}}")
            [
              "grafana"
              "prometheus"
            ];
          assert lib.all (name: lib.elem "multi-user.target" system.systemd.services.${name}.wantedBy) [
            "prometheus"
            "loki"
            "grafana"
          ];
          assert system.services.grafana.settings.server.http_addr == "127.0.0.1";
          assert system.services.grafana.settings.unified_alerting.enabled;
          assert
            system.systemd.services.grafana.serviceConfig.EnvironmentFile == [
              system.age.secrets.grafana-telegram.path
            ];
          assert system.age.secrets.grafana-telegram.owner == "grafana";
          assert system.monitoring.grafanaAlerting ? telegram;
          assert quiet.systemd.services.grafana.serviceConfig.EnvironmentFile == [ ];
          assert
            quiet.services.grafana.settings.paths.provisioning
            != system.services.grafana.settings.paths.provisioning;
          assert system.services.grafana.settings.plugins.preinstall_disabled;
          assert
            map (plugin: plugin.pname) system.services.grafana.declarativePlugins == [
              "prometheus"
              "loki"
            ];
          assert system.services.prometheus.stateDir == "prometheus";
          assert system.services.prometheus.checkConfig == "syntax-only";
          assert lib.hasInfix "promtool check config "
            system.systemd.services.prometheus.serviceConfig.ExecStartPre;
          assert !(system.systemd.services.prometheus.unitConfig ? ConditionPathIsDirectory);
          assert system.services.loki.dataDir == "/var/lib/loki";
          assert !(system.systemd.services.loki.unitConfig ? ConditionPathIsDirectory);
          assert system.services.grafana.settings.paths.data == "/var/lib/grafana/data";
          assert
            system.systemd.services.grafana.unitConfig.ConditionFileNotEmpty == "/var/lib/grafana/secret-key";
          test "monitoring-tests" [ pkgs.prometheus.cli ] ''
            promtool check config --syntax-only ${json "prometheus.yml" monitoring.scrapeConfig}
            promtool check rules ${
              json "alerts.yml" {
                groups = [
                  {
                    name = "homelab";
                    rules = alerts;
                  }
                ];
              }
            }
          '';
      };
    };
}
