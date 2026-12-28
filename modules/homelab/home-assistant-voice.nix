{ config, ... }:
let
  inherit (config.meta) piAddress macMiniAddress;
  ports = {
    piper = 10200;
    faster-whisper = 10300;
  };
  local = port: "127.0.0.1:${toString port}";
in
{
  flake.modules.nixos.home-assistant-voice =
    { lib, pkgs, ... }:
    {
      services.wyoming = {
        piper.servers.assist = {
          enable = true;
          uri = "tcp://${local ports.piper}";
          voice = "en_US-lessac-medium";
          zeroconf.enable = false;
        };
        faster-whisper.servers.assist = {
          enable = true;
          uri = "tcp://${local ports.faster-whisper}";
          sttLibrary = "faster-whisper";
          language = "en";
          model = "small.en";
          beamSize = 1;
          extraArgs = [
            "--compute-type"
            "int8"
            "--cpu-threads"
            "4"
          ];
          zeroconf.enable = false;
        };
      };

      networking.firewall.interfaces.tailscale0.allowedTCPPorts = lib.attrValues ports;

      # Wyoming has no client authentication. Only the Pi may reach the local servers.
      systemd.services =
        lib.mapAttrs' (
          name: _:
          lib.nameValuePair "wyoming-${name}-assist" {
            serviceConfig = {
              Restart = "on-failure";
              RestartSec = "30s";
            };
          }
        ) ports
        // lib.mapAttrs' (
          name: port:
          let
            backend = "wyoming-${name}-assist.service";
          in
          lib.nameValuePair "assist-${name}-forward" {
            wantedBy = [ "multi-user.target" ];
            wants = [ backend ];
            after = [
              backend
              "tailscaled.service"
            ];
            serviceConfig = {
              ExecStart = "${lib.getExe pkgs.socat} TCP4-LISTEN:${toString port},bind=${macMiniAddress},range=${piAddress}/32,reuseaddr,fork TCP4:${local port}";
              DynamicUser = true;
              NoNewPrivileges = true;
              ProtectHome = true;
              PrivateDevices = true;
              Restart = "on-failure";
              RestartSec = "15s";
            };
          }
        ) ports;
    };
}
