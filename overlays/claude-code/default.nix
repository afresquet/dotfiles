# Use the manifest until nixpkgs catches up. Never downgrade a newer package.
_final: prev:
let
  manifest = prev.lib.importJSON ./manifest.json;
in
{
  claude-code =
    if prev.lib.versionOlder manifest.version prev.claude-code.version then
      prev.claude-code
    else
      prev.claude-code.override { inherit manifest; };
}
