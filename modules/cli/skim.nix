{
  flake.modules.homeManager.skim = {
    programs.skim = {
      enable = true;
      # Avoid colliding with fzf's Ctrl-R / Ctrl-T / Alt-C shell bindings.
      enableBashIntegration = false;
      enableZshIntegration = false;
    };
  };
}
