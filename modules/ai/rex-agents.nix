# Lets Rex resume coding agents after its server restarts (a reboot included):
# Rex only brings a conversation back when the agent's session-start hook
# reported it. The hook is the one `rex skill setup` would add, declared here
# because home-manager owns the agents' settings files. Through /bin/sh as
# upstream writes it, since its redirection isn't valid in every shell an agent
# may run hooks with (the login shell is nushell).
{ self, ... }:
let
  hook =
    {
      lib,
      config,
      agent,
    }:
    {
      type = "command";
      command = "/bin/sh -c ${lib.escapeShellArg "${lib.getExe config.programs.rex.package} __internal session-start --agent ${agent} --feature-session-naming=false 2>/dev/null || true"}";
      timeout = 5;
    };
in
{
  flake.modules.homeManager.rex-claude =
    { lib, config, ... }:
    {
      imports = with self.modules.homeManager; [
        rex
        claude
      ];

      programs.claude-code.settings.hooks.SessionStart = [
        {
          hooks = [
            (hook {
              inherit lib config;
              agent = "claude";
            })
          ];
        }
      ];
    };

  flake.modules.homeManager.rex-codex =
    { lib, config, ... }:
    {
      imports = with self.modules.homeManager; [
        rex
        codex
      ];

      programs.codex.hooks.SessionStart = [
        {
          hooks = [
            (
              hook {
                inherit lib config;
                agent = "codex";
              }
              // {
                statusMessage = "Loading Rex terminal context";
              }
            )
          ];
        }
      ];
    };
}
