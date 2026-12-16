{ self, ... }:
{
  flake.modules.homeManager.antigravity-cli =
    { config, ... }:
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
          session = config.agentsTelegramBridge "antigravity" config.programs.antigravity-cli.package;
        };
      };
    };

  # Unattended sessions (the agents module). Antigravity's own sandbox can't
  # be used here (agy 1.5.21): on Linux its server never came up, and on macOS
  # it denies every outbound connection but its proxy's, with no setting for a
  # unix socket, so nix can't reach its daemon. So it runs unconfined inside
  # Anthropic's sandbox-runtime (srt), the runtime behind Claude Code's
  # sandbox, with the same rules as Claude's settings. srt confines the whole
  # agent, its file tools included, which costs three things the other agents
  # don't give up:
  # - agy's sign-in (~/.gemini) is readable by its own commands, and they
  #   reach Google's domains as it does.
  # - agy listens on random localhost ports, so every localhost port is open
  #   to it (allowLocalBinding).
  # - agy is a Go program, and Go verifies TLS through macOS's trust service,
  #   which srt documents as a possible way out (enableWeakerNetworkIsolation).
  flake.modules.darwin.antigravity-cli =
    { lib, pkgs, ... }:
    {
      imports = [ self.modules.darwin.agents ];

      agents.antigravity = {
        package = pkgs.antigravity-cli;
        unfree = [ "antigravity-cli" ];
        # None: the session user signs in itself, once, so the sessions run
        # on the subscription rather than an API key.
        secret = null;
        model = "gemini-4-neon-medium";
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
            # agy's API and sign-in.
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
                  allowUnixSockets = lib.optionals network unixSockets;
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
              # No network beyond agy's own.
              read = {
                write = false;
                sandbox = sandbox {
                  write = [ ];
                  network = false;
                };
              };
              write = {
                write = true;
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
