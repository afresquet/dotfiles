{ self, config, ... }:
let
  # Deploy the published flake so timers never activate local edits.
  inherit (config.meta) repo;

  lockHash = builtins.hashFile "sha256" (self + "/flake.lock");

  etcLock = "dotfiles-lock";
  system.environment.etc.${etcLock}.text = lockHash;
in
{
  flake.modules.nixos.overnight-upgrades = {
    imports = [ self.modules.nixos.auto-upgrade ];

    autoUpgrade = {
      allowReboot = true;
      dates = "02..05:00";
    };
    system.autoUpgrade.rebootWindow = {
      lower = "02:00";
      upper = "06:00";
    };
  };

  flake.modules.nixos.auto-upgrade =
    {
      lib,
      config,
      pkgs,
      ...
    }:
    let
      cfg = config.autoUpgrade;

      # A missed reboot window leaves the new profile staged but inactive.
      # Retry until it runs. Boot-only desktops intentionally stay staged.
      deployedLock =
        if cfg.allowReboot && cfg.operation == "switch" then
          "/run/current-system/etc/${etcLock}"
        else
          "/nix/var/nix/profiles/system/etc/${etcLock}";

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
          # Stage desktop upgrades for reboot to avoid restarting a live graphical session.
          default = "switch";
        };

        dates = lib.mkOption {
          type = lib.types.str;
          default = "00/4:00";
          description = "systemd calendar expression for when to check for a new flake.lock.";
        };

        allowReboot = lib.mkEnableOption "rebooting after an upgrade that changed the kernel, initrd or kernel modules";

        notify = lib.mkEnableOption "desktop notifications when the upgrade starts and finishes";
      };

      config = {
        system.autoUpgrade = {
          enable = true;
          # Bypass Nix's cached flake after the gate detects a new lock.
          flags = [ "--refresh" ];
          flake = "${repo}#${config.networking.hostName}";
          inherit (cfg) operation allowReboot dates;
          persistent = true;
        };

        systemd.services.nixos-upgrade = lib.mkMerge [
          {
            # ExecCondition skips unchanged locks before the notification hooks run.
            serviceConfig.ExecCondition = lib.escapeShellArgs [
              (lib.getExe pkgs.upgrade-pending)
              repo
              deployedLock
            ];
          }

          # A notification failure must not block an upgrade.
          (lib.mkIf cfg.notify {
            serviceConfig = {
              ExecStartPre = notify "start";
              ExecStopPost = notify "stop";
            };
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

      # A changed plist makes launchd kill the upgrade during activation.
      # Keep store paths out of it.
      environment.systemPackages = [
        pkgs.upgrade-pending
      ];

      launchd.daemons.auto-upgrade.serviceConfig = {
        Label = "org.nixos.auto-upgrade";
        # A missed run can fire before launchd mounts /nix.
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
        # launchd has no ExecCondition. Treat exit 1 as a skip and propagate errors.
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
              # The switch rewrites its own unit. Prevent sd-switch from stopping it mid-activation.
              X-SwitchMethod = "keep-old";
            };
            Service = {
              Type = "oneshot";
              ExecCondition = checkCommand;
              ExecStart = lib.getExe upgradeScript;
              Environment = lib.optional cfg.notify "NOTIFY_DESKTOP=1";
            }
            // lib.optionalAttrs cfg.notify {
              ExecStartPre = "-${notify "start"}";
              ExecStopPost = "-${notify "stop"}";
            };
          };
          systemd.user.timers.home-manager-auto-upgrade = {
            Unit.Description = "Home-manager switch when the published flake.lock changes";
            Timer = {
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
              # Home Manager unloads changed agents during activation. Use a stable
              # profile path so this switch survives its own reload.
              ProgramArguments = [ "${config.home.profileDirectory}/bin/home-manager-auto-upgrade" ];
              StartInterval = 4 * 60 * 60;
              StandardOutPath = "${config.home.homeDirectory}/Library/Logs/home-manager-auto-upgrade.log";
              StandardErrorPath = "${config.home.homeDirectory}/Library/Logs/home-manager-auto-upgrade.log";
            };
          };
        })
      ];
    };
}
