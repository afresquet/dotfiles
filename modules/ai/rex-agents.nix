# What `rex skill setup` installs into the coding agents, declared here because
# home-manager owns their settings files: the session-start hook, without which
# Rex can't resume a conversation after its server restarts (a reboot
# included), and the skill that hook points the agent at.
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

      # Upstream's hook, but naming rex by its store path instead of relying on
      # the agent's PATH, so `rex skill status` calls it outdated. Through
      # /bin/sh as upstream writes it, since its redirection isn't valid in
      # every shell an agent may run hooks with (the login shell is nushell).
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
