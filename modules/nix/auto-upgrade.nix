{ self, config, ... }:
let
  # GitHub's main rather than the local checkout: the flake-update workflow
  # only commits a flake.lock once every configuration builds, and uncommitted
  # local work never gets deployed by a timer.
  inherit (config.meta) repo;

  # The lock a configuration was built from, for upgrade-pending to compare
  # against main's.
  lockHash = builtins.hashFile "sha256" (self + "/flake.lock");

  # What the nixos and darwin modules share.
  etcLock = "dotfiles-lock";
  system.environment.etc.${etcLock}.text = lockHash;
in
{
  flake.modules.nixos.auto-upgrade =
    {
      lib,
      config,
      pkgs,
      ...
    }:
    let
      cfg = config.autoUpgrade;

      # Read from the system profile rather than /etc: with operation = "boot"
      # the running system stays the old one until a reboot, and comparing
      # against it would rebuild every few hours until then.
      deployedLock = "/nix/var/nix/profiles/system/etc/${etcLock}";

      notify =
        phase:
        "-${lib.getExe pkgs.upgrade-notify} ${
          lib.escapeShellArgs [
            phase
            "System upgrade"
            "journalctl -u nixos-upgrade"
            (if cfg.operation == "boot" then "Applies on next reboot" else "Applied")
          ]
        }";
    in
    {
      imports = [
        self.modules.nixos.primary-user
        system
      ];

      options.autoUpgrade = {
        operation = lib.mkOption {
          type = lib.types.enum [
            "switch"
            "boot"
          ];
          # The desktop aspect picks "boot": switching under a running graphical
          # session restarts services and can swap Hyprland out from under it.
          default = "switch";
        };

        dates = lib.mkOption {
          type = lib.types.str;
          # Every four hours, gated by upgrade-pending (ExecCondition below). A
          # flake.lock the flake-update workflow commits late, or after a failed
          # run is fixed and rerun, deploys within hours instead of waiting a
          # week for a fixed slot that has already passed.
          default = "00/4:00";
          description = "systemd calendar expression for when to check for a new flake.lock.";
        };

        allowReboot = lib.mkEnableOption "rebooting after an upgrade that changed the kernel, initrd or kernel modules";

        notify = lib.mkEnableOption "desktop notifications when the upgrade starts and finishes";
      };

      config = {
        system.autoUpgrade = {
          enable = true;
          # The gate saw a new flake.lock on main; without this, Nix's cached
          # copy of the flake (up to an hour old) would be rebuilt instead.
          flags = [ "--refresh" ];
          flake = "${repo}#${config.networking.hostName}";
          inherit (cfg) operation allowReboot dates;
          # Hosts that were off (the laptop) catch up on next boot.
          persistent = true;
        };

        systemd.services.nixos-upgrade = lib.mkMerge [
          {
            # A skip (exit 1) leaves the unit inactive rather than failed, and
            # happens before ExecStartPre, so a no-op check sends no
            # notification.
            serviceConfig.ExecCondition = lib.escapeShellArgs [
              (lib.getExe pkgs.upgrade-pending)
              repo
              deployedLock
            ];
          }

          # The "-" prefix in `notify`: a failed notification must never block
          # or fail the upgrade.
          (lib.mkIf cfg.notify {
            serviceConfig = {
              ExecStartPre = notify "start";
              ExecStopPost = notify "stop";
            };
            # nixos-upgrade runs as root, so upgrade-notify hands the desktop
            # notification to this user's session bus.
            environment = {
              NOTIFY_DESKTOP = "1";
              NOTIFY_USER = config.system.primaryUser;
            };
          })
        ];
      };
    };

  flake.modules.darwin.auto-upgrade =
    { config, pkgs, ... }:
    {
      imports = [ system ];

      # nix-darwin has no system.autoUpgrade; this is the launchd equivalent of
      # the nixos module above. darwin-rebuild always switches, so /etc holds
      # the deployed configuration's lock.

      # Run through /run/current-system rather than by store path: activation
      # reloads a daemon whose plist changed, which would kill the upgrade
      # mid-switch. With no store paths in it, the plist stays the same.
      environment.systemPackages = [
        pkgs.upgrade-pending
      ];

      launchd.daemons.auto-upgrade.serviceConfig = {
        Label = "org.nixos.auto-upgrade";
        # wait4path: /nix is mounted by a separate launchd job and may not be
        # there yet if a missed run fires right at boot. darwin-rebuild from
        # the current system sets its own PATH, which includes Determinate's
        # nix in /nix/var/nix/profiles/default/bin.
        ProgramArguments = [
          "/bin/sh"
          "-c"
          ''
            /bin/wait4path /nix/store
            bin=/run/current-system/sw/bin
            # 1 is "nothing new"; anything else is a broken gate, so fail.
            "$bin/upgrade-pending" "$1" /etc/${etcLock} || { rc=$?; [ "$rc" -eq 1 ] && exit 0; exit "$rc"; }
            exec "$bin/darwin-rebuild" switch --refresh --flake "$0"
          ''
          "${repo}#${config.networking.hostName}"
          repo
        ];
        # Every four hours, gated by upgrade-pending like the NixOS hosts: a
        # flake.lock the flake-update workflow commits late, or after a failed
        # run is fixed and rerun, deploys within hours instead of a week later.
        StartInterval = 4 * 60 * 60;
        StandardOutPath = "/var/log/auto-upgrade.log";
        StandardErrorPath = "/var/log/auto-upgrade.log";
      };
    };

  flake.modules.homeManager.auto-upgrade =
    {
      lib,
      config,
      pkgs,
      ...
    }:
    let
      cfg = config.autoUpgrade;

      name = cfg.configuration;

      # The lock this configuration was built from, for upgrade-pending to
      # compare against main's. home-manager always activates, so the linked
      # file is the deployed configuration's.
      lockFile = "dotfiles/lock";
      deployedLock = "${config.xdg.dataHome}/${lockFile}";

      checkCommand = lib.escapeShellArgs [
        (lib.getExe pkgs.upgrade-pending)
        repo
        deployedLock
      ];

      upgradeScript = pkgs.writeShellApplication {
        name = "home-manager-auto-upgrade";
        text = ''
          # Timer and launchd environments have a bare PATH; home-manager shells
          # out to nix, which lives in the system/default profile.
          export PATH="/run/current-system/sw/bin:/nix/var/nix/profiles/default/bin:$PATH"
        ''
        # On Linux the systemd unit runs the gate as ExecCondition, so a skip
        # doesn't fire the notification hooks. launchd has no such slot. Exit 1
        # is "nothing new"; anything else is a broken gate, so fail.
        + lib.optionalString pkgs.stdenv.hostPlatform.isDarwin ''
          ${checkCommand} || { rc=$?; [ "$rc" -eq 1 ] && exit 0; exit "$rc"; }
        ''
        + ''
          exec ${switch}
        '';
      };

      switch = "${lib.getExe config.programs.home-manager.package} switch --refresh --flake ${lib.escapeShellArg "${repo}#${name}"}";

      notify =
        phase:
        "${lib.getExe pkgs.upgrade-notify} ${
          lib.escapeShellArgs [
            phase
            "Home Manager upgrade"
            "journalctl --user -u home-manager-auto-upgrade"
          ]
        }";
    in
    {
      options.autoUpgrade = {
        # The linux-desktop aspect turns them on.
        notify = lib.mkEnableOption "desktop notifications when the switch starts and finishes";

        configuration = lib.mkOption {
          type = lib.types.str;
          example = "pi@Home-Server";
          description = "This configuration's name in the flake's homeConfigurations, which the timer switches to.";
        };
      };

      config = lib.mkMerge [
        {
          assertions = [
            {
              assertion = self.homeConfigurations ? ${name};
              message = "autoUpgrade: no homeConfigurations.\"${name}\" in the flake; it switches to <username>@<hostname>.";
            }
          ];

          xdg.dataFile.${lockFile}.text = lockHash;
        }

        (lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
          systemd.user.services.home-manager-auto-upgrade = {
            Unit = {
              Description = "Switch home-manager to the published dotfiles flake";
              # The switch this unit runs rewrites the unit itself (a flake
              # update changes its ExecStart path), and sd-switch would then
              # stop it mid-activation, killing the switch at reloadSystemd.
              # Upstream's services.home-manager.autoUpgrade does the same.
              X-SwitchMethod = "keep-old";
            };
            Service = {
              Type = "oneshot";
              # Exit 1 skips the unit without failing it, and happens before
              # ExecStartPre, so a no-op check sends no notification.
              ExecCondition = checkCommand;
              ExecStart = lib.getExe upgradeScript;
              Environment = lib.optional cfg.notify "NOTIFY_DESKTOP=1";
            }
            # "-": a failed notification must never block or fail the upgrade.
            // lib.optionalAttrs cfg.notify {
              ExecStartPre = "-${notify "start"}";
              ExecStopPost = "-${notify "stop"}";
            };
          };
          systemd.user.timers.home-manager-auto-upgrade = {
            Unit.Description = "Home-manager switch when the published flake.lock changes";
            Timer = {
              # Every four hours, like the NixOS hosts' system.autoUpgrade: a
              # flake.lock the flake-update workflow commits late, or after a
              # failed run is fixed and rerun, deploys within hours.
              OnCalendar = "00/4:00";
              Persistent = true;
            };
            Install.WantedBy = [ "timers.target" ];
          };
        })

        (lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
          home.packages = [ upgradeScript ];

          launchd.agents.home-manager-auto-upgrade = {
            enable = true;
            config = {
              # Through the profile, not the store path: home-manager boots out
              # any agent whose plist changed, which would kill the switch this
              # agent is running (launchd has no keep-old like sd-switch). A
              # stable path keeps the plist identical across generations.
              ProgramArguments = [ "${config.home.profileDirectory}/bin/home-manager-auto-upgrade" ];
              # Every four hours, like the Mac mini's system auto-upgrade.
              StartInterval = 4 * 60 * 60;
              StandardOutPath = "${config.home.homeDirectory}/Library/Logs/home-manager-auto-upgrade.log";
              StandardErrorPath = "${config.home.homeDirectory}/Library/Logs/home-manager-auto-upgrade.log";
            };
          };
        })
      ];
    };
}
