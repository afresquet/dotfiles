{
  flake.modules.homeManager.dotfiles-sync =
    {
      lib,
      config,
      pkgs,
      ...
    }:
    let
      interval = 15;

      syncScript = pkgs.writeShellApplication {
        name = "dotfiles-sync";
        runtimeInputs = with pkgs; [
          coreutils
          git
          openssh
        ];
        runtimeEnv = {
          GIT_TERMINAL_PROMPT = "0";
          GIT_SSH_COMMAND = "ssh -o BatchMode=yes";
        };
        text = ''
          dir=${lib.escapeShellArg "${config.home.homeDirectory}/dotfiles"}
          cd "$dir" 2>/dev/null || exit 0
        ''
        + builtins.readFile ./dotfiles-sync.sh;
      };
    in
    {
      config = lib.mkMerge [
        { home.packages = [ syncScript ]; }

        (lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
          systemd.user.services.dotfiles-sync = {
            Unit.Description = "Fetch and pull the dotfiles repo when it applies cleanly";
            Service = {
              Type = "oneshot";
              ExecStart = lib.getExe syncScript;
            };
          };
          systemd.user.timers.dotfiles-sync = {
            Unit.Description = "Sync the dotfiles repo every ${toString interval} minutes";
            Timer = {
              OnBootSec = "2min";
              OnUnitActiveSec = "${toString interval}min";
            };
            Install.WantedBy = [ "timers.target" ];
          };
        })

        (lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
          launchd.agents.dotfiles-sync = {
            enable = true;
            config = {
              ProgramArguments = [ (lib.getExe syncScript) ];
              StartInterval = interval * 60;
              RunAtLoad = true;
              StandardOutPath = "${config.home.homeDirectory}/Library/Logs/dotfiles-sync.log";
              StandardErrorPath = "${config.home.homeDirectory}/Library/Logs/dotfiles-sync.log";
            };
          };
        })
      ];
    };
}
