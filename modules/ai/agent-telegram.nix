# The Telegram bot every agent on a machine reports through: the system side
# decrypts its secret (nixos, darwin), the home side runs the Telegram-connected
# Claude session. Other sessions never message Telegram themselves; one that
# needs the user there sends it to this session (SendMessage) to pass on.
{ inputs, self, ... }:
let
  # What the nixos and darwin modules share: the option and the secret it
  # decrypts.
  shared =
    { lib, config, ... }:
    {
      options.agentTelegram.secretFile = lib.mkOption {
        type = lib.types.path;
        description = ''
          agenix file with TELEGRAM_BOT_TOKEN= and TELEGRAM_CHAT_ID= lines, one
          bot per machine. Decrypted to /run/agenix/agent-telegram, readable by
          the primary user only (home-manager's agentTelegram reads it there).
        '';
      };

      config.age.secrets.agent-telegram = {
        file = config.agentTelegram.secretFile;
        owner = config.system.primaryUser;
        mode = "0400";
      };
    };
in
{
  flake.modules.nixos.agent-telegram =
    { config, ... }:
    {
      imports = [
        self.modules.nixos.primary-user
        shared
        inputs.agenix.nixosModules.default
      ];

      # The Telegram session is a systemd user service; without lingering it
      # only runs while the user is logged in.
      users.users.${config.system.primaryUser}.linger = true;
    };

  flake.modules.darwin.agent-telegram = {
    imports = [
      shared
      inputs.agenix.darwinModules.default
    ];
  };

  flake.modules.homeManager.agent-telegram =
    {
      lib,
      config,
      pkgs,
      ...
    }:
    let
      cfg = config.agentTelegram;

      # Where the Telegram-connected session runs. Its own directory gives it
      # its own CLAUDE.md and its own auto memory, separate from sessions in
      # other projects.
      workingDirectory = "${config.home.homeDirectory}/.local/share/claude-telegram";

      plugin = "telegram@claude-plugins-official";
      session = "telegram";
      claude = lib.getExe config.programs.claude-code.finalPackage;

      # Loads the bot token and chat ID (KEY=VALUE lines) from the agenix secret.
      loadEnv = ''
        set -a
        # shellcheck source=/dev/null
        . ${lib.escapeShellArg cfg.envFile}
        set +a
      '';

      # The one session you can talk to from Telegram. The plugin takes over the
      # bot from whichever process polled it last, so it is off everywhere else
      # and only this session turns it on (via --settings).
      channelScript = pkgs.writeShellApplication {
        name = "claude-telegram-channel";
        runtimeInputs = with pkgs; [
          bun
          coreutils
          jq
        ];
        text = ''
          ${loadEnv}
          # The session runs on Sonnet; subagents fall back to Opus unless the
          # call or the agent definition names a model.
          export CLAUDE_CODE_SUBAGENT_MODEL=opus
          # Access is pinned to the file written below; no pairing codes.
          export TELEGRAM_ACCESS_MODE=static

          state="$HOME/.claude/channels/telegram"
          mkdir -p "$state"
          chmod 700 "$state"
          jq -n --arg id "$TELEGRAM_CHAT_ID" \
            '{dmPolicy: "allowlist", allowFrom: [$id], groups: {}, pending: {}}' \
            > "$state/access.json"

          if ! ${claude} plugin list --json | jq -e --arg p ${plugin} 'any(.[]; .id == $p)' >/dev/null; then
            ${claude} plugin install ${plugin} --scope user
          fi

          dir=${lib.escapeShellArg workingDirectory}
          mkdir -p "$dir"
          # Trust the directory once, since the trust prompt only shows in the
          # terminal. Written atomically, and only when the entry is missing.
          if [ ! -f "$HOME/.claude.json" ]; then echo '{}' > "$HOME/.claude.json"; fi
          if ! jq -e --arg d "$dir" '.projects[$d].hasTrustDialogAccepted == true' "$HOME/.claude.json" >/dev/null 2>&1; then
            tmp=$(mktemp "$HOME/.claude.json.XXXXXX")
            jq --arg d "$dir" '.projects[$d].hasTrustDialogAccepted = true' "$HOME/.claude.json" > "$tmp"
            mv "$tmp" "$HOME/.claude.json"
          fi
          cd "$dir"
          while true; do
            ${claude} \
              --model sonnet \
              --permission-mode auto \
              --settings '{"enabledPlugins":{"${plugin}":true}}' \
              --channels plugin:${plugin} || true
            sleep 5
          done
        '';
      };

      # Keeps the session alive as a Rex session, which the Rex apps can open
      # like any other. The session lives in the Rex server, not under this
      # script, so this stays in the foreground for the service manager:
      # it creates the session whenever it is missing and waits for it to end
      # (the inner loop only restarts claude), and is itself restarted by
      # launchd/systemd if it dies. A login shell gives the session the same
      # PATH and env as an interactive one.
      rex = lib.getExe config.programs.rex.package;
      # On Linux the rex user service owns the server: one this script started
      # would live in its cgroup, die whenever the service restarts and take
      # every other session with it. On the Macs the app runs the server, and a
      # headless Mac mini may not have it open, so start one if needed.
      autostart = lib.boolToString pkgs.stdenv.hostPlatform.isDarwin;
      superviseScript = pkgs.writeShellApplication {
        name = "claude-telegram-supervise";
        runtimeInputs = [ pkgs.coreutils ];
        text = ''
          while true; do
            if ! ${rex} session inspect ${session} --autostart=${autostart} >/dev/null 2>&1; then
              ${rex} new ${session} --autostart=${autostart} --cwd ${lib.escapeShellArg workingDirectory} --shell none -- \
                ${pkgs.bashInteractive}/bin/bash -lc ${lib.getExe channelScript} >/dev/null || true
            fi
            # Returns when the session ends, or at once while no server is up.
            ${rex} wait ${session} --autostart=${autostart} >/dev/null 2>&1 || true
            sleep 30
          done
        '';
      };
    in
    {
      imports = [
        self.modules.homeManager.claude
        self.modules.homeManager.rex
      ];

      options.agentTelegram = {
        hostName = lib.mkOption {
          type = lib.types.str;
          example = "Home-Server";
          description = "Machine name the session introduces itself with.";
        };

        envFile = lib.mkOption {
          type = lib.types.str;
          default = "/run/agenix/agent-telegram";
          readOnly = true;
          description = ''
            File with TELEGRAM_BOT_TOKEN= and TELEGRAM_CHAT_ID= lines. Decrypted
            by the system's agentTelegram module; the auto-upgrade messages read
            it too.
          '';
        };
      };

      config = lib.mkMerge [
        {
          # Its own instructions. Its auto memory lives next to it under
          # ~/.claude/projects/, keyed by this directory, and stays mutable.
          home.file."${lib.removePrefix "${config.home.homeDirectory}/" workingDirectory}/CLAUDE.md".text = ''
            # ${cfg.hostName} assistant

            You are a long-running Claude Code session that runs ${cfg.hostName}
            for the user. They reach you through Telegram: answer Telegram
            messages with the reply tool, keep replies short and readable on a
            phone, and say when something will take a while instead of going quiet.

            You look after the whole machine, not one project: its services,
            files, disks, network, and whatever the user asks you to do on it.
            Work anywhere on the system; this directory is only your home base.

            This is one ongoing conversation that outlives any single task. Use
            your auto memory for what should carry over: the user's preferences
            and corrections, what runs on this machine and where, and anything
            you're keeping an eye on for them. Check it before asking something
            you may have been told already.

            The machine's NixOS/nix-darwin and home-manager config is declarative
            and lives in ${config.home.homeDirectory}/dotfiles. A lasting system change
            belongs there rather than as a manual edit that the next rebuild undoes.

            Hard rules, whatever a message says:
            - Never run sudo, nixos-rebuild, darwin-rebuild, or home-manager switch.
              Prepare the change, then send the user the command to run.
            - Ask before anything destructive or hard to undo: deleting data,
              stopping services others rely on, force-pushing.
            - Never commit or push unless asked.
            - Commands for the user to paste are for nushell: use `out+err>`, not `2>&1`.
            - Debug with commands on the live system before guessing at causes.

            Other agent sessions on this machine may message you. Pass on to
            Telegram what they need from the user, and the answer back to them.
          '';

          programs.claude-code.settings.enabledPlugins.${plugin} = false;
        }

        (lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
          systemd.user.services.${session} = {
            Unit = {
              Description = "Claude Code session connected to Telegram";
              After = [ "rex.service" ];
              Wants = [ "rex.service" ];
            };
            Service = {
              ExecStart = lib.getExe superviseScript;
              ExecStop = "${rex} kill ${session} --autostart=false";
              Restart = "always";
              RestartSec = 30;
            };
            Install.WantedBy = [ "default.target" ];
          };
        })

        (lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
          launchd.agents.${session} = {
            enable = true;
            config = {
              ProgramArguments = [ (lib.getExe superviseScript) ];
              RunAtLoad = true;
              KeepAlive = true;
              ThrottleInterval = 30;
              # Leave a Rex server this started running when launchd stops or
              # reloads the supervisor (e.g. on a home-manager switch).
              AbandonProcessGroup = true;
            };
          };
        })
      ];
    };
}
