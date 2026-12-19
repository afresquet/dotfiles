# Home Manager owns the agent settings, so install the Rex session hook
# here. Without it Rex can't resume conversations after a restart.
{ self, ... }:
{
  flake.modules.homeManager.rex-agents =
    {
      lib,
      config,
      pkgs,
      ...
    }:
    let
      # Not `rex`: that would shadow the aspect of that name in `imports`.
      rexExe = lib.getExe config.programs.rex.package;

      # Use the store path even though Rex reports the hook as outdated.
      # Run it through sh because Nushell cannot parse the redirection.
      hook = agent: {
        type = "command";
        command = "/bin/sh -c ${lib.escapeShellArg "${rexExe} __internal session-start --agent ${agent} --feature-session-naming=false 2>/dev/null || true"}";
        timeout = 5;
      };

      # Written by rex itself so it matches the packaged version; it is a stub
      # that sends the agent to the CLI's guide, the same for every agent.
      skill = "${pkgs.runCommand "rex-skill" { } ''
        HOME=$PWD ${rexExe} --autostart=false skill setup --agent claude >/dev/null
        cp -r .claude/skills/rex $out
      ''}";
    in
    {
      imports = with self.modules.homeManager; [
        rex
        claude
        codex
      ];

      programs.claude-code = {
        skills.rex = skill;
        settings.hooks.SessionStart = [ { hooks = [ (hook "claude") ]; } ];
      };

      programs.codex = {
        skills.rex = skill;
        hooks.SessionStart = [
          { hooks = [ (hook "codex" // { statusMessage = "Loading Rex terminal context"; }) ]; }
        ];
      };
    };
}
