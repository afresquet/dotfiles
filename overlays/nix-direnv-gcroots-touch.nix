# Touching watched .rc files triggers reloads in other shells
# (nix-community/nix-direnv#786, fixed by #790). Touch only the GC root.
# Patch in preFixup because resholve copies the original source into $out.
_final: prev: {
  nix-direnv = prev.nix-direnv.overrideAttrs (old: {
    preFixup = ''
      direnvrc=$out/share/nix-direnv/direnvrc
      if ! grep -qF '"''${layout_dir}"/flake-profile-* ' "$direnvrc"; then
        echo "nix-direnv no longer touches flake-profile-*: nix-community/nix-direnv#790 is released, drop overlays/nix-direnv-gcroots-touch.nix" >&2
        exit 1
      fi
      chmod u+w "$direnvrc"
      substituteInPlace "$direnvrc" --replace-fail \
        '"''${layout_dir}"/flake-profile-* ' \
        '"''${layout_dir}"/flake-profile-???????????????????????????????????????? '
    ''
    + old.preFixup;
  });
}
