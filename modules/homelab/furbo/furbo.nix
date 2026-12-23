{ self, ... }:
{
  flake.modules.nixos.furbo =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      user = config.system.primaryUser;
      secret = ../../../secrets/furbo-bridge.age;
      credentials = "/run/agenix/furbo-bridge";
      version = "1.3.16";
      src = pkgs.fetchFromGitHub {
        owner = "willbeeching";
        repo = "ha-furbo";
        rev = "16596ad85a0b4beb22a3870db72b6dc41d0e4918";
        hash = "sha256-utO2Em71UdAml/q8j88bWIbd198uauyUCTIRPw1pJ2A=";
      };
      # Build locally in the user's Podman store. The proprietary SDK must stay out of public caches.
      context = pkgs.runCommand "furbo-bridge-${version}" { } ''
        cp -r ${src}/furbo-bridge "$out"
        chmod u+w "$out" "$out/Dockerfile"
        grep -Fx 'version: "${version}"' "$out/config.yaml"
        substituteInPlace "$out/Dockerfile" --replace-fail 'FROM python:' 'FROM docker.io/library/python:'
      '';
      launcher = pkgs.writeShellApplication {
        name = "furbo-bridge";
        runtimeInputs = [
          pkgs.coreutils
          pkgs.podman
          pkgs.systemd
        ];
        runtimeEnv = {
          FURBO_CONTEXT = context;
          FURBO_IMAGE = "localhost/ha-furbo:${version}-${
            builtins.substring 0 12 (builtins.baseNameOf context.outPath)
          }";
          FURBO_CODE = ./bridge;
          FURBO_CREDENTIALS = credentials;
        };
        text = builtins.readFile ./launch.sh;
      };
    in
    {
      imports = with self.modules.nixos; [
        podman
        primary-user
      ];
      users.users.${user}.linger = true;
      environment.systemPackages = [ launcher ];
      age.secrets = lib.optionalAttrs (builtins.pathExists secret) {
        furbo-bridge = {
          file = secret;
          owner = user;
          mode = "0400";
          path = credentials;
        };
      };
      systemd.user.services.furbo = {
        description = "Furbo 360 bridge";
        wantedBy = [ "default.target" ];
        unitConfig = {
          ConditionUser = user;
          ConditionPathExists = [
            credentials
            "%h/.local/share/ha-furbo/data/furbo_session.json"
          ];
        };
        serviceConfig = {
          ExecStart = "${lib.getExe launcher} serve";
          Restart = "always";
          RestartSec = 10;
          TimeoutStopSec = 20;
          UMask = "0077";
          LimitCORE = 0;
          StandardOutput = "null";
          StandardError = "null";
        };
      };
    };
}
