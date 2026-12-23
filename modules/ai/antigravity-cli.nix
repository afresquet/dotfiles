{ self, ... }:
{
  flake.modules.homeManager.antigravity-cli =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    {
      imports = [
        self.modules.homeManager.agents
        self.modules.homeManager.allowed-unfree
      ];

      programs.antigravity-cli = {
        enable = true;
        mutableSettings = true;
      };

      allowedUnfree = [ "antigravity-cli" ];

      agents.antigravity = {
        name = "Antigravity";
        inherit (config.programs.antigravity-cli) package;
        instructions = "AGENTS.md";
        memory = "notes.md in this directory";
        telegram = {
          channel = false;
          session =
            args:
            config.agentsTelegramBridge "antigravity" config.programs.antigravity-cli.package (
              args
              // {
                # The headless Linux session has no desktop keyring.
                loadEnv =
                  args.loadEnv
                  + lib.optionalString pkgs.stdenv.hostPlatform.isLinux ''
                    export AGY_CLI_FORCE_FILE_TOKEN_STORAGE=true
                  '';
              }
            );
        };
      };
    };

  # The entire noninteractive session runs inside sandbox-runtime.
  flake.modules.nixos.antigravity-cli =
    { lib, pkgs, ... }:
    {
      imports = [ self.modules.nixos.agents ];

      agents.antigravity = {
        package = pkgs.antigravity-cli;
        unfree = [ "antigravity-cli" ];
        secret = null;
        model = null;
        privatePaths = [ ".gemini" ];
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
            state = "${home}/.gemini";
            # srt points the sandboxed TMPDIR at /tmp/claude unless told
            # otherwise, and that directory may be another user's.
            tmp = "${home}/.cache/tmp";
            domains = [
              "antigravity.google"
              "*.antigravity.google"
              "*.googleapis.com"
              "accounts.google.com"
            ];
            sandbox =
              { write, network }:
              {
                network = {
                  allowedDomains = domains ++ lib.optionals network allowedDomains;
                  deniedDomains = [ ];
                  allowLocalBinding = true;
                };
                filesystem = {
                  denyRead = denied;
                  allowRead = [ ];
                  allowWrite = [
                    state
                    tmp
                  ]
                  ++ write;
                  denyWrite = [ ];
                };
                # agy runs every command in a pty.
                allowPty = true;
                enableWeakerNetworkIsolation = true;
              };
          in
          {
            sandboxExe = lib.getExe pkgs.sandbox-runtime;
            sandboxTmp = tmp;
            phases = {
              read = {
                write = false;
                sandbox = sandbox {
                  write = [ ];
                  network = false;
                };
              };
              write = {
                write = true;
                inherit unixSockets;
                socketGuard = pkgs.runCommandCC "github-agent-socket-guard" { } ''
                  $CC -O2 -Wall -Wextra -Werror ${./agents/socket-guard.c} -o "$out"
                '';
                sandbox = sandbox {
                  write = writable;
                  network = true;
                };
              };
            };
          };
        transcript = ''
          if .event == "step_update" then
            .step_update | select((.state == "DONE" or .state == "ERROR") and .step_type == "tool") |
            "🔧 \(.tool_info.name // .tool_name) \(.tool_info.parameters | short)\n   ↳ \(.tool_info.output // .tool_info.error | short)"
          elif .event == "result" then
            .result | "✅ \(.status) after \((.duration_seconds // 0) / 60 | floor) min: \(.response // .error | short)"
          else empty end'';
      };
    };
}
