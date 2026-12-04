{
  flake.modules.homeManager.ghostty = {
    programs.ghostty = {
      enable = true;

      settings = {
        window-decoration = false;
        # Over SSH, use TERM=xterm-256color so less/tmux/nvim on hosts without
        # the xterm-ghostty entry don't complain. Not `ssh-terminfo`: it
        # installs the entry by running a POSIX shell script on the remote,
        # which every host's login shell (nushell) can't parse.
        #
        # Parser is additive (parsePackedStruct in ghostty's src/cli/args.zig
        # starts from struct defaults), so naming just `ssh-env` keeps
        # cursor/title/path defaults on. Use `no-X` to disable individual flags.
        shell-integration-features = "ssh-env";
      };
    };
  };
}
