# lldb 23.1.7 fails to build on aarch64-darwin (xcrun codesign not found) and
# is uncached on cache.nixos.org. Pin Darwin to cached llvmPackages_22.lldb
# until nixpkgs fixes lldb 23's codesigning step.
_final: prev: {
  lldb =
    if !prev.stdenv.hostPlatform.isDarwin then
      prev.lldb
    else if prev.lldb.version != "23.1.7" then
      throw "lldb ${prev.lldb.version}: check if aarch64-darwin builds without xcrun codesign and drop overlays/lldb-darwin.nix"
    else
      prev.llvmPackages_22.lldb;
}
