{
  # For apps that only ship as a signed macOS bundle. Homebrew itself is
  # installed by hand; nix-darwin calls it at /opt/homebrew, so it needn't be
  # on PATH.
  flake.modules.darwin.homebrew.homebrew = {
    enable = true;
    # Refresh the taps and upgrade the casks on every activation, so nobody
    # has to run `brew update` by hand.
    onActivation = {
      autoUpdate = true;
      upgrade = true;
    };
  };
}
