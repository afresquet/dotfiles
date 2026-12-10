# Home-Server: the Raspberry Pi 5. Its system runs the stable nixpkgs that
# nixos-raspberrypi pins (for its binary cache); its home config uses unstable,
# which has packages stable lacks (claude-code, hunk).
{
  inputs,
  self,
  config,
  ...
}:
let
  inherit (config.meta) keys tailnet;
in
{
  flake.nixosConfigurations.Home-Server = inputs.nixos-raspberrypi.lib.nixosSystem {
    system = "aarch64-linux";
    modules = [
      (
        {
          config,
          lib,
          pkgs,
          ...
        }:
        {
          imports = with self.modules.nixos; [
            inputs.nixos-raspberrypi.nixosModules.raspberry-pi-5.base
            inputs.nixos-raspberrypi.nixosModules.sd-image
            server
            home-assistant
            zigbee
            qbittorrent
            arr
            navidrome
            git-server
            slskd
            aurral
            jellyfin
            attic
            obsidian-livesync
            projector
            agent-telegram
          ];

          networking.hostName = "Home-Server";
          system.primaryUser = "pi";

          assertions =
            let
              stablePkgs =
                inputs.nixos-raspberrypi.inputs.nixpkgs.legacyPackages.${pkgs.stdenv.hostPlatform.system};
            in
            [
              {
                assertion = lib.versionOlder stablePkgs.slskd.version "0.26";
                message = "home-server: stable nixpkgs now has slskd ${stablePkgs.slskd.version}, which reads the 0.26 database; drop slskd from the unstable overlay in modules/hosts/home-server/home-server.nix";
              }
            ];

          agentTelegram.secretFile = ../../../secrets/agent-telegram-home-server.age;
          # The harvest project (fresquet-harvest-system), substituted by the Mac
          # mini. Public: only the tailnet reaches Attic, so pulls need no token.
          attic.caches.fhs = {
            public = true;
            retention = "30 days";
            maxSize = 5 * 1024 * 1024 * 1024;
          };
          monitoring.serverHost = "alvaros-mac-mini.${tailnet}";

          home-assistant-container = {
            hacs.enable = true;
            packages = {
              dune_weaver = ./home-assistant/dune-weaver.yaml;
              laundry_done = ./home-assistant/laundry-done.yaml;
              nyx_food = ./home-assistant/nyx-food.yaml;
              samsung_tv = ./home-assistant/samsung-tv.yaml;
            };
          };
          # The Dune Weaver table's web UI, on the LAN (HA talks to it by IP).
          reverseProxy.services.dune-weaver.upstream = "192.168.0.37:80";
          projector = {
            address = "192.168.0.201";
            fireTvAddress = "192.168.0.135";
          };
          zigbee.device = "/dev/serial/by-id/usb-ITead_Sonoff_Zigbee_3.0_USB_Dongle_Plus_121080dc0ca1ef11824eaaa361ce3355-if00-port0";
          # `extraUpFlags` is only applied when an unauthenticated node runs
          # `tailscale up`. Reconcile routes on every activation for an already
          # authenticated server as well.
          services.tailscale = {
            useRoutingFeatures = "server";
            extraSetFlags = [
              "--advertise-routes=192.168.0.37/32"
            ];
          };

          nixpkgs.overlays = [
            # The Pi's system runs the stable nixpkgs nixos-raspberrypi pins (for its
            # kernel cache), but these services move fast and stable lags well behind
            # (Jellyfin 10.11 on stable vs 12.x here). Take them from the unstable
            # `nixpkgs` input instead. Not safe to drop until stable catches up: these
            # apps migrate their databases forward, and going back to stable's older
            # versions would downgrade them. pihole-exporter is here for 1.3's fix
            # of scrapes that stall after one times out (stable has 1.2). Nixflix
            # targets unstable and wants Lidarr 3.1.6+ (stable has 3.1.0) and Aurral
            # 3.1+ (stable has 2.10); slskd's database is 0.26's, which stable's
            # 0.24 can't read.
            (
              final: _:
              let
                cachedPkgs = inputs.nixpkgs.legacyPackages.${final.stdenv.hostPlatform.system};
              in
              {
                inherit (cachedPkgs)
                  bazarr
                  grafana-alloy
                  jellyfin
                  lidarr
                  aurral
                  prometheus-pihole-exporter
                  prowlarr
                  qbittorrent-nox
                  radarr
                  seerr
                  slskd
                  sonarr
                  ;
              }
            )
          ];

          # Hand DNS over to Pi-hole (so the Pi resolves *.ts.net via the dnsmasq
          # forwarder we add in pihole.nix). Without this, NetworkManager would
          # rewrite resolv.conf with the router's DNS on every link change.
          networking.networkmanager.dns = "none";
          networking.nameservers = [ "127.0.0.1" ];

          age.secrets.desktop-mac = {
            file = ../../../secrets/desktop-mac.age;
            owner = config.system.primaryUser;
          };
          environment.systemPackages = [
            (pkgs.writeShellApplication {
              name = "wake-desktop";
              text = ''
                exec ${lib.getExe pkgs.wakeonlan} "$(<${config.age.secrets.desktop-mac.path})"
              '';
            })
          ];

          # Headless: nobody is around to reboot it for a kernel update.
          # Upgrade (and so possibly reboot) only overnight, checking hourly so a
          # flake.lock committed during the day still lands that night. The reboot
          # window catches a boot-time catch-up run: that one still switches, but
          # the new kernel waits for the next reboot.
          autoUpgrade = {
            allowReboot = true;
            dates = "02..05:00";
          };
          system.autoUpgrade.rebootWindow = {
            lower = "02:00";
            upper = "06:00";
          };

          # Raspberry Pi kernels ship with the memory cgroup controller disabled by
          # default to save a few % of overhead. Without it, /sys/fs/cgroup/.../memory.*
          # files don't exist, so cAdvisor and systemd_exporter report 0 for all
          # container/unit memory metrics. Re-enabling requires a reboot.
          boot.kernelParams = [
            "cgroup_enable=memory"
            "cgroup_memory=1"
            # Silent full-system freezes (journal just stops) started with the
            # 6.18.59 kernel, three in three days. Pi 5 + NVMe reports with the
            # same symptom point at NVMe/PCIe power saving
            # (home-assistant/operating-system#5098), so the drive and link stay
            # out of low-power states. The Pi has been stable with this, so it
            # stays on for good rather than being retested on each kernel bump.
            "nvme_core.default_ps_max_latency_us=0"
            "pcie_aspm=off"
            # The USB hard drive (Toshiba Canvio, 0480:0900) resets its link
            # every few hours on UAS, with UDMA CRC errors and the odd failed
            # read; another port didn't help. `u` makes it use usb-storage
            # instead: a bit slower, plenty for streaming. Check with
            # `ls /sys/bus/usb/drivers/usb-storage/` (should list 2-1:1.0).
            "usb-storage.quirks=0480:0900:u"
          ];

          # Turn partial hangs into a reboot as well: the kernel panics on a soft
          # lockup or a task stuck in D state (e.g. blocked on storage) for 120s,
          # and reboots 10s after any panic instead of sitting there forever. The
          # hardware watchdog below covers hard lockups.
          boot.kernel.sysctl = {
            "kernel.softlockup_panic" = 1;
            "kernel.hung_task_panic" = 1;
            "kernel.panic" = 10;
          };
          # Silences the 26.11 default-change warning on stateVersion 25.05.
          boot.zfs.forceImportRoot = false;

          # Disable the system-wide NSS cache daemon (nsncd). It runs in the host's
          # network namespace and resolves all NSS lookups via the host's resolv.conf,
          # which means services inside the VPN namespace (qBittorrent, slskd) end
          # up using the ISP's DNS (Livebox) and inheriting its torrent-site DNS
          # poisoning. Without nscd, each process does its own NSS lookups in its own
          # network namespace.
          services.nscd.enable = false;
          system.nssModules = lib.mkForce [ ];
          # avahi.nix enables nssmdns, which would otherwise leave mdns*_minimal
          # in nsswitch.conf pointing at libraries stripped by nssModules = [].
          services.avahi = {
            nssmdns4 = lib.mkForce false;
            nssmdns6 = lib.mkForce false;
          };
          # The VPN-confined units (qBittorrent, slskd, the WireGuard exporter) have
          # InaccessiblePaths=/run/nscd, which assumes nscd is running. Create an
          # empty target so their mount-namespace setup succeeds.
          systemd.tmpfiles.rules = [ "d /run/nscd 0755 root root -" ];

          fileSystems."/mnt/hdd" = {
            device = "/dev/disk/by-label/hdd";
            fsType = "ext4";
            options = [
              "noatime"
              "nofail"
            ];
          };

          # zram first: compressed RAM-backed swap absorbs memory-pressure spikes
          # without touching disk. With 8 GiB RAM and zstd, 50% gives ~4 GiB of zram
          # which typically holds ~10-12 GiB of cold pages.
          zramSwap = {
            enable = true;
            algorithm = "zstd";
            memoryPercent = 50;
          };

          # Disk swapfile on the NVMe as a backstop for whatever zram can't hold.
          # Lower priority than zram (NixOS gives zram priority 5 by default), so the
          # kernel only spills here once zram is full.
          swapDevices = [
            {
              device = "/var/lib/swapfile";
              size = 4096; # MiB
            }
          ];

          # smartd sends SMART ENABLE to every drive it monitors at startup. The
          # USB hard drive shipped with SMART disabled, which left smartctl_exporter
          # failing with exit status 4 and no health metrics for it. Listed by id
          # rather than autodetected because the USB drive needs `-d sat` to be
          # reached through its bridge.
          services.smartd = {
            enable = true;
            autodetect = false;
            devices = [
              {
                device = "/dev/disk/by-id/ata-TOSHIBA_MQ04UBB400_Z1BAT1QNT";
                # -n standby,q skips SMART polls while the drive is spun down.
                options = "-d sat -n standby,q";
              }
              { device = "/dev/disk/by-id/nvme-CT500P310SSD8_25475480C930"; }
            ];
          };

          # Arm the hardware watchdog: a hard freeze (kernel lockup, no log) then
          # reboots on its own instead of waiting for someone to pull the plug.
          # 15s is the BCM2835 watchdog's maximum.
          systemd.settings.Manager.RuntimeWatchdogSec = "15s";

          users.users.${config.system.primaryUser} = {
            isNormalUser = true;
            initialPassword = "pi";
            extraGroups = [
              "wheel"
              "networkmanager"
            ];
            description = "Pi";
            # The nushell the home config (unstable) is written for, not the
            # system's stable one, which can lag behind its config syntax.
            shell = lib.mkForce self.homeConfigurations."pi@Home-Server".config.programs.nushell.package;
            openssh.authorizedKeys.keys = with keys; [
              afresquet
              alvaroDesktop
              alvaroLaptop
              alvarosMacMini
              alvaroPhone
              rexPhone
            ];
          };

          # Packages built and signed on the Mac mini (its `secret-key-files`).
          # The nixos-raspberrypi cache comes with its `lib.nixosSystem`.
          nix.settings.extra-trusted-public-keys = [
            "alvaros-mac-mini-1:giqVho0+L/l5+xMGZSyys7ntJxXAD+ga/zH/kELChBY="
          ];

          system.stateVersion = "25.05";
        }
      )
    ];
  };

  flake.homeConfigurations."pi@Home-Server" = inputs.home-manager.lib.homeManagerConfiguration {
    pkgs = import inputs.nixpkgs {
      system = "aarch64-linux";
      overlays = [
        self.overlays.additions
        self.overlays.modifications
      ];
    };
    modules = [
      {
        imports = with self.modules.homeManager; [
          base
          auto-upgrade
          agent-telegram
        ];

        home.username = self.nixosConfigurations.Home-Server.config.system.primaryUser;
        nixosAllowedUnfree = self.nixosConfigurations.Home-Server.config.allowedUnfree;
        autoUpgrade.configuration = "pi@Home-Server";
        agentTelegram.hostName = "Home-Server";

        home.stateVersion = "25.05";

        programs.helix.settings.editor.clipboard-provider = "termcode";

        # nh 4.5 activates through `systemd-run --output=cat`, which the
        # stable systemd this system runs doesn't know; use the system's nh.
        programs.nh.package = self.nixosConfigurations.Home-Server.config.programs.nh.package;
      }
    ];
  };
}
