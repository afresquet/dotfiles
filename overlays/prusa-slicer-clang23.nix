# prusa-slicer 2.9.8 fails under Clang 23 because line_alg::distance_to*
# signatures take const Vec<Dim<L>, Scalar<L>> &point, which Clang 23 tries to
# deduce against Eigen::CwiseUnaryOp expressions from .cast<...>(). Wrap the
# parameter in a non-deduced context until nixpkgs patches or updates it.
_final: prev: {
  prusa-slicer =
    if prev.lib.versionOlder prev.clangStdenv.cc.version "23" then
      prev.prusa-slicer
    else if prev.prusa-slicer.version != "2.9.8" then
      throw "prusa-slicer ${prev.prusa-slicer.version}: check if Line.hpp builds with Clang ${prev.clangStdenv.cc.version} and drop overlays/prusa-slicer-clang23.nix"
    else
      prev.prusa-slicer.overrideAttrs (old: {
        postPatch = (old.postPatch or "") + ''
          substituteInPlace src/libslic3r/Line.hpp --replace-fail \
            'const Vec<Dim<L>, Scalar<L>> &point' \
            'const std::common_type_t<Vec<Dim<L>, Scalar<L>>> &point'
        '';
      });
}
