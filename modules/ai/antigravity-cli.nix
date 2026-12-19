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

  # Antigravity's sandbox blocks the Nix daemon socket on macOS. Run the
  # whole agent under sandbox-runtime instead. Its commands share access
  # to the login and Google endpoints. Local binding and the macOS trust
  # service are required for its server and Go TLS verification.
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
