# The Telegram bot every agent on a machine reports through: the system side
# decrypts its secret (nixos, darwin), the home side runs the Telegram-connected
# session of a coding agent from the agents module. An agent with a channel
# of its own (Claude Code's plugin) answers there itself, and other sessions
# never message Telegram: one that needs the user there sends it to this
# session (SendMessage) to pass on. For the others a bridge runs each message
# as a turn of theirs.
{
  inputs,
  self,
  config,
  ...
}:
let
  inherit (config) meta;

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

      # The coding agent the session runs, from the agents module, which
      # knows how each one reaches Telegram; nothing here depends on which
      # it is.
      agent = config.agents.${cfg.agent};
      inherit (agent.telegram) channel;

      # Where the Telegram-connected session runs. Its own directory gives it
      # its own instructions and its own memory, separate from sessions in
      # other projects. Every agent shares it, so notes kept here outlive a
      # switch of agent (Claude's auto memory lives in ~/.claude/projects,
      # keyed by this path).
      workingDirectory = "${config.home.homeDirectory}/.local/share/telegram";

      session = "telegram";

      # Loads the bot token and chat ID (KEY=VALUE lines) from the agenix secret.
      loadEnv = ''
        set -a
        # shellcheck source=/dev/null
        . ${lib.escapeShellArg cfg.envFile}
        set +a
      '';

      sessionScript = agent.telegram.session { inherit loadEnv workingDirectory; };

      # Keeps the session alive as a Rex session, which the Rex apps can open
      # like any other. The session lives in the Rex server, not under this
      # script, so this stays in the foreground for the service manager:
      # it creates the session and waits for it to end (the inner loop only
      # restarts the agent), and is itself restarted by launchd/systemd if it
      # dies. A login shell gives the session the same PATH and env as an
      # interactive one.
      #
      # It never adopts a `telegram` session it finds: after a reboot or a
      # server restart Rex restores the session with its command dropped, as a
      # bare shell that would never end. Each agent run starts a new
      # conversation anyway, so replacing a live one loses nothing.
      rex = lib.getExe config.programs.rex.package;
      # On Linux the rex user service owns the server: one this script started
      # would live in its cgroup, die whenever the service restarts and take
      # every other session with it. On the Macs the app runs the server, and a
      # headless Mac mini may not have it open, so start one if needed.
      autostart = lib.boolToString pkgs.stdenv.hostPlatform.isDarwin;
      superviseScript = pkgs.writeShellApplication {
        name = "${cfg.agent}-telegram-supervise";
        runtimeInputs = [ pkgs.coreutils ];
        text = ''
          while true; do
            ${rex} session kill ${session} --autostart=${autostart} >/dev/null 2>&1 || true
            ${rex} new ${session} --autostart=${autostart} --cwd ${lib.escapeShellArg workingDirectory} --shell none -- \
              ${lib.getExe pkgs.bashInteractive} -lc ${lib.escapeShellArg "exec ${lib.getExe sessionScript}"} >/dev/null || true
            # Returns when the session ends, or at once while no server is up.
            ${rex} wait ${session} --autostart=${autostart} >/dev/null 2>&1 || true
            sleep 30
          done
        '';
      };
    in
    {
      imports = [
        # Every agent `agentTelegram.agent` can name.
        self.modules.homeManager.claude
        self.modules.homeManager.codex
        self.modules.homeManager.antigravity-cli
        self.modules.homeManager.rex
      ];

      options.agentTelegram = {
        agent = lib.mkOption {
          type = lib.types.enum (lib.attrNames config.agents);
          default = meta.agent;
          description = "Coding agent the session runs (the agents module defines them).";
        };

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
          # Its own instructions.
          home.file."${lib.removePrefix "${config.home.homeDirectory}/" workingDirectory}/${agent.instructions}".text =
            ''
              # ${cfg.hostName} assistant

              You are a long-running ${agent.name} session that runs ${cfg.hostName}
              for the user. They reach you through Telegram: ${
                if channel then
                  "answer Telegram messages with the reply tool,"
                else
                  "every message you get comes from there and your final answer is sent back as the reply, so"
              } keep replies short and readable on a
              phone${lib.optionalString channel ", and say when something will take a while instead of going quiet"}.

              You look after the whole machine, not one project: its services,
              files, disks, network, and whatever the user asks you to do on it.
              Work anywhere on the system; this directory is only your home base.

              This is one ongoing conversation that outlives any single task. Use
              ${agent.memory} for what should carry over: the user's preferences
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
              ${lib.optionalString channel ''

                Other agent sessions on this machine may message you. Pass on to
                Telegram what they need from the user, and the answer back to them.
              ''}'';
        }

        (lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
          systemd.user.services.${session} = {
            Unit = {
              Description = "${agent.name} session connected to Telegram";
              After = [ "rex.service" ];
              Wants = [ "rex.service" ];
            };
            Service = {
              ExecStart = lib.getExe superviseScript;
              ExecStop = "-${rex} kill ${session} --autostart=false";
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
