{ self, ... }:
{
  flake.modules.nixos.bazarr-whisper =
    { pkgs, lib, ... }:
    let
      port = "9000";
    in
    {
      imports = [
        self.modules.nixos.arr
        self.modules.nixos.podman
      ];

      virtualisation.oci-containers.containers.bazarr-whisper = {
        image = "docker.io/onerahmet/openai-whisper-asr-webservice:latest";
        ports = [ "127.0.0.1:${port}:9000" ];
        volumes = [ "bazarr-whisper-cache:/root/.cache" ];
        environment = {
          ASR_ENGINE = "faster_whisper";
          ASR_MODEL = "small";
          ASR_DEVICE = "cpu";
          ASR_QUANTIZATION = "int8";
          ASR_CPU_THREADS = "4";
          MODEL_IDLE_TIMEOUT = "300";
        };
        extraOptions = [
          "--cpus=4"
          "--memory=3g"
          "--cap-drop=ALL"
          "--security-opt=no-new-privileges"
        ];
      };

      services.bazarr = {
        # Bazarr 1.6.3 also scores Whisper in the regular search loop and
        # offers English translations for unmatched audio languages.
        package = pkgs.bazarr.overrideAttrs (old: {
          patches = (old.patches or [ ]) ++ [ ./bazarr-whisper.patch ];
        });
        settings = {
          general = {
            enabled_providers = lib.mkAfter [ "whisperai" ];
            use_whisper_fallback = true;
            use_whisper_fallback_series = true;
            use_whisper_fallback_on_import = false;
          };
          whisperai = {
            endpoint = "http://127.0.0.1:${port}";
            pass_video_name = false;
            timeout = 3600;
          };
          subsync.checker.blacklisted_providers = [ "whisperai" ];
        };
      };
    };
}
