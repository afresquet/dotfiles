# Podman only pulls missing images. Enable auto-update so mutable tags keep moving.
{
  flake.modules.nixos.podman =
    { lib, ... }:
    {
      options.virtualisation.oci-containers.containers = lib.mkOption {
        type = lib.types.attrsOf (
          lib.types.submodule { labels."io.containers.autoupdate" = lib.mkDefault "registry"; }
        );
      };

      config = {
        virtualisation = {
          podman = {
            enable = true;
            autoPrune.enable = true;
          };
          oci-containers.backend = "podman";
        };

        systemd.timers.podman-auto-update.wantedBy = [ "timers.target" ];
      };
    };
}
