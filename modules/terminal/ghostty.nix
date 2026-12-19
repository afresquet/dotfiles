{
  flake.modules.homeManager.ghostty = {
    programs.ghostty = {
      enable = true;

      settings = {
        window-decoration = false;
        # Use xterm-256color on hosts without Ghostty terminfo. The ssh-terminfo
        # installer sends POSIX shell code that the remote Nushell cannot parse.
        shell-integration-features = "ssh-env";
      };
    };
  };
}
