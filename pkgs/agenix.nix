{ pkgs, inputs, ... }:
inputs.agenix.packages.${pkgs.stdenv.hostPlatform.system}.default
