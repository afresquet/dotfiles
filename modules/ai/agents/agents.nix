# The registry of coding agents the unattended modules can run (the GitHub
# agent, the Telegram session). Each agent's own aspect (claude.nix,
# codex.nix, antigravity-cli.nix) adds its entry, with everything that
# differs between them: package, credentials, default model, how a session is
# confined, how it reaches Telegram. The modules that run one take it by name
# and never ask which it is; `meta.agent` is their default. sessions.py is
# the other half: it turns an entry into the command for one session, and
# telegram_bridge.py is how an agent without a Telegram channel answers there.
{
  flake.modules.darwin.agents =
    { lib, pkgs, ... }:
    {
      options = {
        agents = lib.mkOption {
          type = lib.types.attrsOf lib.types.raw;
          default = { };
          description = ''
            The coding agents, by name, as their aspects define them. Each has:
            - `package`, and `unfree`, the names to allow for it;
            - `secret`, the agenix secret with its credentials (or null), which
              the module that runs it decrypts for the session's user;
            - `model`, what it runs unless told otherwise (null: its own default);
            - `session`, a function from what its sessions may touch (`name`,
              `home`, `denied`, `writable`, `unixSockets`, `allowedDomains`) to
              the agent-specific part of what sessions.py takes: the
              confinement of a `read` and a `write` phase, and whatever else
              its session function reads;
            - `transcript`, a jq filter that turns one event of its session
              output into lines to show (with `short` defined). No
              apostrophes: it ends up inside single quotes.
          '';
        };

        agentSessions = lib.mkOption {
          type = lib.types.package;
          readOnly = true;
          description = "Python module `agent_sessions` (sessions.py): the command for a session of any of the agents.";
        };
      };

      config.agentSessions = pkgs.python3Packages.toPythonModule (
        pkgs.runCommand "agent-sessions" { nativeBuildInputs = [ pkgs.python3Packages.flake8 ]; } ''
          flake8 --show-source --ignore E501 ${./sessions.py}
          install -Dm644 ${./sessions.py} $out/${pkgs.python3.sitePackages}/agent_sessions.py
        ''
      );
    };

  flake.modules.homeManager.agents =
    { lib, pkgs, ... }:
    let
      bridge = pkgs.writers.writePython3Bin "telegram-bridge" {
        flakeIgnore = [ "E501" ];
      } (builtins.readFile ./telegram_bridge.py);
    in
    {
      options = {
        agents = lib.mkOption {
          type = lib.types.attrsOf lib.types.raw;
          default = { };
          description = ''
            The coding agents, by name, as their aspects define them. Each has:
            - `name`, what to call it, and `package`;
            - `instructions`, the file it reads its instructions from in the
              directory it runs in;
            - `memory`, where it keeps what should outlive a conversation;
            - `telegram.channel`, whether it answers Telegram itself, through a
              reply tool, and can pass messages on for other sessions (otherwise
              each message is a turn and its answer the reply);
            - `telegram.session`, a function from `loadEnv` (shell that loads
              the bot's token and chat ID) and `workingDirectory` to the program
              that runs the session.
          '';
        };

        agentsTelegramBridge = lib.mkOption {
          type = lib.types.raw;
          readOnly = true;
          description = ''
            `telegram.session` for an agent without a Telegram channel of its
            own, from its name and package: the bridge polls the bot and runs
            each message as a turn of the agent (telegram_bridge.py knows how).
          '';
        };
      };

      config.agentsTelegramBridge =
        name: package:
        { loadEnv, workingDirectory }:
        pkgs.writeShellApplication {
          name = "${name}-telegram-bridge";
          runtimeInputs = [ pkgs.coreutils ];
          text = ''
            ${loadEnv}
            dir=${lib.escapeShellArg workingDirectory}
            mkdir -p "$dir"
            cd "$dir"
            exec ${lib.getExe bridge} ${lib.escapeShellArg name} ${lib.getExe package}
          '';
        };
    };
}
