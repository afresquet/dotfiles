{ self, ... }:
{
  flake.modules.homeManager.codex =
    { config, ... }:
    {
      imports = [ self.modules.homeManager.agents ];

      programs.codex = {
        enable = true;
        mutableSettings = true;
        enableMcpIntegration = true;
      };

      agents.codex = {
        name = "Codex";
        inherit (config.programs.codex) package;
        instructions = "AGENTS.md";
        memory = "notes.md in this directory";
        telegram = {
          channel = false;
          session = config.agentsTelegramBridge "codex" config.programs.codex.package;
        };
      };
    };

  # Unattended sessions (the agents module).
  flake.modules.darwin.codex =
    { lib, pkgs, ... }:
    {
      imports = [ self.modules.darwin.agents ];

      agents.codex = {
        package = pkgs.codex;
        unfree = [ ];
        # An auth.json (from `codex login`, copied out of ~/.codex), which
        # only seeds the session user's: Codex rewrites its own as it
        # refreshes the login.
        secret = "codex-agent-auth";
        # Whatever the CLI defaults to.
        model = null;
        session =
          {
            home,
            denied,
            writable,
            unixSockets,
            allowedDomains,
            ...
          }:
          let
            stateDir = "${home}/.codex";
            # A permission profile, passed on the command line: the same
            # writes, hidden paths and network as Claude's settings. Nothing
            # here drops attribution: codex adds none.
            profile =
              {
                base,
                write,
                network,
              }:
              {
                extends = base;
                filesystem =
                  lib.genAttrs write (_: "write")
                  # auth.json, the login seeded from the secret.
                  // lib.genAttrs (denied ++ [ stateDir ]) (_: "deny");
              }
              // lib.optionalAttrs network {
                network = {
                  enabled = true;
                  domains = lib.genAttrs allowedDomains (_: "allow");
                  unix_sockets = lib.genAttrs unixSockets (_: "allow");
                };
              };
          in
          {
            inherit stateDir;
            phases = {
              # No network for its commands.
              read = profile {
                base = ":read-only";
                write = [ ];
                network = false;
              };
              write = profile {
                base = ":workspace";
                write = writable;
                network = true;
              };
            };
          };
        transcript = ''
          if .type == "item.completed" then
            .item |
            if .type == "agent_message" then "💬 \(.text)"
            elif .type == "reasoning" then "💭 \(.text? // empty)"
            elif .type == "command_execution" then
              "🔧 \(.command | short)\n   ↳ \(.aggregated_output | short)"
            elif .type == "file_change" then "🔧 edit \(.changes | map(.path) | join(" "))"
            else empty end
          elif .type == "turn.completed" then "✅ done"
          elif .type == "turn.failed" or .type == "error" then "❌ \(. | short)"
          else empty end'';
      };
    };
}
