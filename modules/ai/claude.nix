{ self, ... }:
{
  flake.modules.homeManager.claude =
    {
      lib,
      config,
      pkgs,
      ...
    }:
    let
      claudeExe = lib.getExe config.programs.claude-code.finalPackage;
      telegramPlugin = "telegram@claude-plugins-official";

      # Keep usage data private even when the runtime directory falls back to /tmp.
      cacheSetup = ''
        umask 077
        CACHE_DIR="''${XDG_RUNTIME_DIR:-''${TMPDIR:-/tmp}}/claude-usage-$(id -u)"
        mkdir -p "$CACHE_DIR"
        CACHE_FILE="$CACHE_DIR/usage"
      '';

      fetchUsageScript = pkgs.writeShellApplication {
        name = "claude-fetch-usage";
        runtimeInputs = with pkgs; [
          coreutils
          jq
          curl
        ];
        runtimeEnv.LC_ALL = "C.UTF-8";
        text = cacheSetup + builtins.readFile ./claude-fetch-usage.sh;
      };

      statusLineScript = pkgs.writeShellApplication {
        name = "claude-statusline";
        runtimeInputs = with pkgs; [
          coreutils
          jq
          git
        ];
        runtimeEnv.LC_ALL = "C.UTF-8";
        runtimeEnv.CLAUDE_FETCH_USAGE = lib.getExe fetchUsageScript;
        text = cacheSetup + builtins.readFile ./claude-statusline.sh;
      };

      direnvExportScript = pkgs.writeShellApplication {
        name = "claude-direnv-export";
        runtimeInputs = [
          pkgs.jq
          config.programs.direnv.package
        ];
        text = builtins.readFile ./claude-direnv-export.sh;
      };

      direnvExportHook.hooks = [
        {
          type = "command";
          command = lib.getExe direnvExportScript;
        }
      ];

      fetchUsageHook = {
        matcher = "";
        hooks = [
          {
            type = "command";
            command = "${lib.getExe fetchUsageScript} >/dev/null 2>&1 &";
          }
        ];
      };
    in
    {
      imports = [
        self.modules.homeManager.agents
        self.modules.homeManager.allowed-unfree
      ];

      programs.claude-code = {
        enable = true;

        mutableSettings = true;
        enableMcpIntegration = true;

        settings = {
          theme = "dark";
          verbose = false;
          outputStyle = "Concise";
          agentPushNotifEnabled = true;
          attribution = {
            commit = "";
            pr = "";
          };
          statusLine = {
            type = "command";
            command = lib.getExe statusLineScript;
            padding = 0;
          };
          hooks = {
            PreToolUse = [ fetchUsageHook ];
            Stop = [ fetchUsageHook ];
            SessionStart = [ direnvExportHook ];
            CwdChanged = [ direnvExportHook ];
          };
          # The Telegram plugin takes over the bot from whichever process
          # polled it last, so it is off everywhere and only the Telegram
          # session (below) turns it on, through --settings.
          enabledPlugins.${telegramPlugin} = false;
        };
      };

      allowedUnfree = [ "claude-code" ];

      agents.claude = {
        name = "Claude Code";
        package = config.programs.claude-code.finalPackage;
        instructions = "CLAUDE.md";
        memory = "your auto memory";
        telegram = {
          channel = true;
          session =
            { loadEnv, workingDirectory }:
            pkgs.writeShellApplication {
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

                if ! ${claudeExe} plugin list --json | jq -e --arg p ${telegramPlugin} 'any(.[]; .id == $p)' >/dev/null; then
                  ${claudeExe} plugin install ${telegramPlugin} --scope user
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
                  ${claudeExe} \
                    --model sonnet \
                    --permission-mode auto \
                    --settings '{"enabledPlugins":{"${telegramPlugin}":true}}' \
                    --channels plugin:${telegramPlugin} || true
                  sleep 5
                done
              '';
            };
        };
      };
    };

  flake.modules.nixos.claude =
    { lib, pkgs, ... }:
    {
      imports = [ self.modules.nixos.agents ];

      agents.claude = {
        package = pkgs.claude-code;
        unfree = [ "claude-code" ];
        privatePaths = [
          ".claude"
          ".claude.json"
        ];
        secret = "claude-agent-token";
        model = "opus";
        session =
          {
            name,
            home,
            denied,
            writable,
            unixSockets,
            allowedDomains,
            ...
          }:
          let
            settings =
              {
                phase,
                write,
                network,
                autoAllowBash,
              }:
              pkgs.writeText "${name}-${phase}.json" (
                builtins.toJSON {
                  sandbox = {
                    enabled = true;
                    failIfUnavailable = true;
                    autoAllowBashIfSandboxed = autoAllowBash;
                    allowUnsandboxedCommands = false;
                    network = {
                      allowedDomains = lib.optionals network allowedDomains;
                      allowUnixSockets = lib.optionals network unixSockets;
                    };
                    filesystem = {
                      allowWrite = write;
                      denyRead = denied;
                    };
                    credentials.envVars = [
                      {
                        name = "CLAUDE_CODE_OAUTH_TOKEN";
                        mode = "deny";
                      }
                    ];
                  };
                  attribution = {
                    commit = "";
                    pr = "";
                  };
                  # Claude's built-in file tools bypass the shell sandbox; keep them out
                  # of denied paths and the daemon's own gitconfig.
                  permissions.deny =
                    lib.concatMap (p: [
                      "Read(/${p}/**)"
                      "Edit(/${p}/**)"
                      "Write(/${p}/**)"
                      "Glob(/${p}/**)"
                      "Grep(/${p}/**)"
                    ]) denied
                    ++ [
                      "Edit(/${home}/.gitconfig)"
                      "Write(/${home}/.gitconfig)"
                    ];
                }
              );
          in
          {
            phases = {
              # In print mode anything not allowed is denied rather than asked.
              read = [
                "--settings"
                "${settings {
                  phase = "read";
                  write = [ ];
                  network = false;
                  autoAllowBash = false;
                }}"
                "--allowedTools"
                "Read"
                "Glob"
                "Grep"
                "Bash(git log*)"
                "Bash(git show*)"
                "Bash(git diff*)"
                "Bash(git status*)"
                "Bash(git blame*)"
                "Bash(git grep*)"
                "Bash(ls *)"
                "Bash(rg *)"
              ];
              write = [
                "--settings"
                "${settings {
                  phase = "write";
                  write = writable;
                  network = true;
                  autoAllowBash = true;
                }}"
                "--permission-mode"
                "acceptEdits"
                "--allowedTools"
                "Read"
                "Edit"
                "Write"
                "Glob"
                "Grep"
                "WebFetch"
                "WebSearch"
                "TodoWrite"
                "Bash"
              ];
            };
          };
        transcript = ''
          if .type == "assistant" then
            .message.content[] |
            if .type == "text" then "💬 \(.text)"
            elif .type == "thinking" then "💭 \(.thinking)"
            elif .type == "tool_use" then
              "🔧 \(.name) \(.input | .command // .file_path // .pattern // .url // . | short)"
            else empty end
          elif .type == "user" then
            .message.content[]? | select(.type? == "tool_result") |
            "   ↳ \(.content | if type == "array" then map(.text? // "") | join(" ") else . end | short)"
          elif .type == "result" then
            "✅ \(.subtype) after \((.duration_ms // 0) / 60000 | floor) min, \(.num_turns // "?") turns"
          else empty end'';
      };
    };
}
