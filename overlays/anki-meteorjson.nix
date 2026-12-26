# In nixos-unstable, orjson is a shim depending on meteorjson, which anki 26.11
# omits from its offline uv wheelhouse. Add meteorjson until nixpkgs includes it.
_final: prev:
let
  orjsonNeedsMeteorjson = prev.lib.any (d: (d.pname or "") == "meteorjson") (
    prev.python3.pkgs.orjson.dependencies or [ ]
  );
in
{
  anki =
    if !orjsonNeedsMeteorjson then
      prev.anki
    else if prev.anki.version != "26.11" then
      throw "anki ${prev.anki.version}: check if uvWheels includes meteorjson and drop overlays/anki-meteorjson.nix"
    else
      prev.anki.overrideAttrs (old: {
        env = old.env // {
          UV_FIND_LINKS = prev.runCommand "anki-uv-wheels-with-meteorjson" { } ''
            if compgen -G "${old.env.UV_FIND_LINKS}/meteorjson-*.whl" > /dev/null; then
              echo "anki uvWheels already includes meteorjson; drop overlays/anki-meteorjson.nix" >&2
              exit 1
            fi
            mkdir -p "$out"
            ln -vsf ${old.env.UV_FIND_LINKS}/*.whl "$out/"
            ln -vsf ${prev.python3.pkgs.meteorjson.dist}/*.whl "$out/"
          '';
        };
      });
}
