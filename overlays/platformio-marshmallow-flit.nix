# platformio-core 6.2.0 pins marshmallow 3.26.1, whose pyproject.toml requires
# flit_core<4, while nixpkgs ships flit-core 4.x. Relax the upper bound until
# nixpkgs updates platformio-core or fixes its marshmallow override.
_final: prev: {
  platformio-core =
    if prev.lib.versionOlder prev.python3.pkgs.flit-core.version "4" then
      prev.platformio-core
    else if prev.platformio-core.version != "6.2.0" then
      throw "platformio-core ${prev.platformio-core.version}: check if marshmallow still pins flit_core<4 and drop overlays/platformio-marshmallow-flit.nix"
    else
      prev.platformio-core.override {
        python3 = prev.python3 // {
          override =
            args:
            prev.python3.override (
              args
              // {
                packageOverrides = prev.lib.composeExtensions (args.packageOverrides or (_: _: { })) (
                  _self: super: {
                    marshmallow =
                      if super.marshmallow.version != "3.26.1" then
                        throw "platformio-core marshmallow ${super.marshmallow.version}: check if flit_core<4 workaround is still needed and drop overlays/platformio-marshmallow-flit.nix"
                      else
                        super.marshmallow.overridePythonAttrs (old: {
                          postPatch = (old.postPatch or "") + ''
                            substituteInPlace pyproject.toml --replace-fail 'flit_core<4' 'flit_core'
                          '';
                        });
                  }
                );
              }
            );
        };
      };
}
