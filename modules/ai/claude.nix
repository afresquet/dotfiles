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

      # Usage and OAuth token caches live in a per-user directory rather than the
      # shared /tmp: $XDG_RUNTIME_DIR on Linux, the per-user $TMPDIR on macOS.
      # umask 077 covers the directory and every file written below.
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
        text = ''
          ${cacheSetup}
          ATTEMPT_FILE="$CACHE_DIR/attempt"
          LOCK_DIR="$CACHE_DIR/lock"
          # Hooks call this on every tool use, from every session; only hit the
          # API once per minute, whether or not the last attempt succeeded.
          USAGE_TTL=60

          age() {
            echo $(( $(date -u +%s) - $(stat -c %Y "$1" 2>/dev/null || echo 0) ))
          }

          if [ -f "$ATTEMPT_FILE" ] && [ "$(age "$ATTEMPT_FILE")" -lt "$USAGE_TTL" ]; then
            exit 0
          fi

          if [ -d "$LOCK_DIR" ] && [ "$(age "$LOCK_DIR")" -ge 30 ]; then
            rmdir "$LOCK_DIR" 2>/dev/null || true
          fi
          mkdir "$LOCK_DIR" 2>/dev/null || exit 0
          trap 'rmdir "$LOCK_DIR" 2>/dev/null || true' EXIT
          touch "$ATTEMPT_FILE"
          rm -f "$CACHE_DIR/token"

          creds=""
          if [ -f "$HOME/.claude/.credentials.json" ]; then
            creds=$(cat "$HOME/.claude/.credentials.json")
          elif [ -x /usr/bin/security ]; then
            creds=$(/usr/bin/security find-generic-password -s "Claude Code-credentials" -w 2>/dev/null || true)
          fi
          token=$(jq -r '.claudeAiOauth.accessToken // empty' <<<"$creds" 2>/dev/null || true)
          if [ -z "$token" ]; then
            exit 0
          fi

          # Pass the bearer token via stdin so it isn't visible in ps/argv.
          usage_json=$(curl -s -m 3 -K - \
            <<<"header = \"authorization: Bearer $token\"" \
            -H "accept: application/json" \
            -H "anthropic-beta: oauth-2025-04-20" \
            -H "user-agent: claude-code/2.1.11" \
            "https://api.anthropic.com/oauth/usage" 2>/dev/null || true)

          if [ -z "$usage_json" ]; then
            exit 0
          fi

          five_h_raw=$(printf '%s' "$usage_json" | jq -r '.five_hour.utilization // empty' 2>/dev/null || true)
          seven_d_raw=$(printf '%s' "$usage_json" | jq -r '.seven_day.utilization // empty' 2>/dev/null || true)
          five_h_reset=$(printf '%s' "$usage_json" | jq -r '.five_hour.resets_at // ""' 2>/dev/null || true)
          seven_d_reset=$(printf '%s' "$usage_json" | jq -r '.seven_day.resets_at // ""' 2>/dev/null || true)
          fable=$(printf '%s' "$usage_json" | jq -r 'first(.limits[]? | select(.kind == "weekly_scoped" and .scope.model.display_name == "Fable") | .percent) // empty' 2>/dev/null || true)

          if [ -n "$five_h_raw" ] && [ -n "$seven_d_raw" ]; then
            five_h=$(printf "%.0f" "$five_h_raw")
            seven_d=$(printf "%.0f" "$seven_d_raw")
            printf '%s\n%s\n%s\n%s\n%s\n' "$five_h" "$seven_d" "$five_h_reset" "$seven_d_reset" "$fable" > "$CACHE_FILE.tmp"
            mv -f "$CACHE_FILE.tmp" "$CACHE_FILE"
          fi
        '';
      };

      statusLineScript = pkgs.writeShellApplication {
        name = "claude-statusline";
        runtimeInputs = with pkgs; [
          coreutils
          jq
          git
        ];
        runtimeEnv.LC_ALL = "C.UTF-8";
        text = ''
          input=$(cat)

          model=$(jq -r '.model.display_name // ""' <<<"$input")

          dir=$(jq -r '.workspace.current_dir // .cwd // ""' <<<"$input")
          dir_name=""
          if [ -n "$dir" ]; then
            dir_name=$(basename -- "$dir")
          fi

          branch=""
          if [ -n "$dir" ] && git -C "$dir" rev-parse --git-dir >/dev/null 2>&1; then
            branch=$(git -C "$dir" symbolic-ref --short HEAD 2>/dev/null \
              || git -C "$dir" rev-parse --short HEAD 2>/dev/null \
              || true)
          fi

          ${cacheSetup}
          five_h=""
          seven_d=""
          five_h_reset=""
          seven_d_reset=""
          fable=""

          if [ -f "$CACHE_FILE" ]; then
            { read -r five_h; read -r seven_d; read -r five_h_reset; read -r seven_d_reset; read -r fable; } <"$CACHE_FILE" || true
          else
            ${lib.getExe fetchUsageScript} >/dev/null 2>&1 &
          fi

          compute_delta() {
            local reset_epoch now_epoch diff days hours minutes
            reset_epoch=$(date -d "$1" +%s 2>/dev/null || true)
            if [ -z "$reset_epoch" ]; then return 0; fi
            now_epoch=$(date -u +%s)
            diff=$(( reset_epoch - now_epoch ))
            if [ "$diff" -le 0 ]; then echo "now"; return 0; fi
            days=$(( diff / 86400 ))
            hours=$(( (diff % 86400) / 3600 ))
            minutes=$(( (diff % 3600) / 60 ))
            if [ "$days" -gt 0 ]; then
              echo "''${days}d ''${hours}h"
            elif [ "$hours" -gt 0 ]; then
              echo "''${hours}h ''${minutes}m"
            else
              echo "''${minutes}m"
            fi
          }

          used=$(jq -r '.context_window.used_percentage // empty' <<<"$input")
          ctx_str=""
          ctx_tokens_str=""
          if [ -n "$used" ]; then
            used_int=$(printf "%.0f" "$used")
            ctx_str="''${used_int}%"
            ctx_used=$(jq -r '(.context_window.current_usage.cache_read_input_tokens + .context_window.current_usage.cache_creation_input_tokens + .context_window.current_usage.input_tokens + .context_window.current_usage.output_tokens) // empty' <<<"$input" 2>/dev/null || true)
            ctx_total=$(jq -r '.context_window.context_window_size // empty' <<<"$input" 2>/dev/null || true)
            if [ -n "$ctx_used" ] && [ -n "$ctx_total" ]; then
              ctx_used_k=$(( ctx_used / 1000 ))
              ctx_total_k=$(( ctx_total / 1000 ))
              ctx_tokens_str="''${ctx_used_k}k/''${ctx_total_k}k"
            fi
          fi

          SEP="\033[90m • \033[0m"

          printf "\033[38;5;208m\033[1m%s\033[22m\033[0m" "$model"
          printf "\033[90m | \033[0m"
          printf "\033[1m\033[38;2;76;208;222m%s\033[22m\033[0m" "$dir_name"
          if [ -n "$branch" ]; then
            printf "%b" "$SEP"
            printf "\033[1m\033[38;2;192;103;222m%s\033[22m\033[0m" "$branch"
          fi

          printf "\n"
          if [ -n "$five_h" ]; then
            printf "\033[38;2;156;162;175m5h %s%%\033[0m" "$five_h"
            if [ -n "$five_h_reset" ]; then
              delta=$(compute_delta "$five_h_reset")
              if [ -n "$delta" ]; then
                printf " \033[2m\033[38;2;156;162;175m(%s)\033[0m" "$delta"
              fi
            fi
          fi
          if [ -n "$seven_d" ]; then
            if [ -n "$five_h" ]; then printf "%b" "$SEP"; fi
            printf "\033[38;2;156;162;175m7d %s%%\033[0m" "$seven_d"
            if [ -n "$seven_d_reset" ]; then
              delta=$(compute_delta "$seven_d_reset")
              if [ -n "$delta" ]; then
                printf " \033[2m\033[38;2;156;162;175m(%s)\033[0m" "$delta"
              fi
            fi
          fi
          if [ -n "$fable" ]; then
            if [ -n "$five_h" ] || [ -n "$seven_d" ]; then printf "%b" "$SEP"; fi
            printf "\033[38;2;156;162;175mfable %s%%\033[0m" "$fable"
          fi
          if [ -n "$ctx_str" ]; then
            printf "\033[90m | \033[0m"
            printf "\033[38;2;156;162;175mctx %s\033[0m" "$ctx_str"
            if [ -n "$ctx_tokens_str" ]; then
              printf " \033[2m\033[38;2;156;162;175m(%s)\033[0m" "$ctx_tokens_str"
            fi
          fi
        '';
      };

      direnvExportScript = pkgs.writeShellApplication {
        name = "claude-direnv-export";
        runtimeInputs = [
          pkgs.jq
          config.programs.direnv.package
        ];
        text = ''
          input=$(cat)
          dir=$(jq -r '.new_cwd // .cwd // empty' <<<"$input")
          if [ -n "''${CLAUDE_ENV_FILE:-}" ] && [ -n "$dir" ] && cd "$dir"; then
            direnv export bash >> "$CLAUDE_ENV_FILE" 2>/dev/null || true
          fi
        '';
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
        # Under ~/.claude/projects/, keyed by the directory, and mutable.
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

  # Unattended sessions (the agents module).
  flake.modules.darwin.claude =
    { lib, pkgs, ... }:
    {
      imports = [ self.modules.darwin.agents ];

      agents.claude = {
        package = pkgs.claude-code;
        unfree = [ "claude-code" ];
        # A Claude Code OAuth token, from `claude setup-token`.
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
                  # No "Generated with Claude Code" footer or Co-Authored-By trailer.
                  attribution = {
                    commit = "";
                    pr = "";
                  };
                  # Claude's file tools aren't Seatbelt-sandboxed; keep them out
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
              # Anything the sandbox allows.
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
