{ inputs, lib, ... }:
let
  sandbox =
    { pkgs, ... }:
    let
      host = pkgs;
      inherit (host.stdenv.hostPlatform) isDarwin system;
      console = if isDarwin then "hvc0" else "ttyS0";
      guest = inputs.nixpkgs.lib.nixosSystem {
        system = lib.replaceString "-darwin" "-linux" system;
        modules = [
          inputs.microvm.nixosModules.microvm
          ({ pkgs, ... }: {
            system.stateVersion = "26.05";
            networking.hostName = "sandbox";
            nix.enable = false;
            microvm = {
              vmHostPackages = host;
              hypervisor = if isDarwin then "vfkit" else "qemu";
              mem = 1024;
              vcpu = 2;
              socket = null;
              interfaces = [ ];
              shares = [ ];
              storeOnDisk = true;
              storeDiskType = "erofs";
            };

            environment.systemPackages = [
              pkgs.nushell
              pkgs.git
              pkgs.curl
              pkgs.file
              pkgs.python3
            ];
            boot.kernelParams = [
              "quiet"
              "systemd.getty_auto=no"
            ];
            systemd.services.sandbox = {
              wantedBy = [ "multi-user.target" ];
              requires = [ "dev-vdb.device" ];
              after = [ "dev-vdb.device" ];
              unitConfig = {
                SuccessAction = "poweroff";
                FailureAction = "poweroff";
              };
              serviceConfig = {
                StandardInput = "tty-force";
                StandardOutput = "tty";
                StandardError = "tty";
                TTYPath = "/dev/${console}";
                TTYReset = true;
              };
              script = ''
                export HOME=/root TERM=xterm-256color
                source /etc/profile
                mkdir -p /work
                cd /work
                # Virtio disk discovery order can differ between boots.
                input=/dev/vdb
                if [[ /dev/vdb -ef /dev/disk/by-label/nix-store ]]; then
                  input=/dev/vda
                fi
                ${lib.getExe pkgs.gnutar} --extract --no-same-owner --file="$input"
                echo "Offline NixOS sandbox. Exit to discard changes."
                exec ${lib.getExe pkgs.nushell} --no-config-file
              '';
            };
          })
        ];
      };
      launcher = pkgs.writeShellApplication {
        name = "sandbox";
        runtimeInputs = [
          pkgs.coreutils
          pkgs.gnutar
        ];
        runtimeEnv = {
          SANDBOX_RUNNER = lib.getExe' guest.config.microvm.declaredRunner "microvm-run";
          SANDBOX_HYPERVISOR = guest.config.microvm.hypervisor;
        };
        text = builtins.readFile ./sandbox.sh;
      };
    in
    {
      environment.systemPackages = [ launcher ];
      # The macOS runner needs these Linux outputs before it can build vfkit's launcher.
      system.build.sandboxGuest = lib.mkIf isDarwin (
        guest.pkgs.writeText "sandbox-guest" ''
          ${guest.config.microvm.kernel.out}
          ${guest.config.microvm.initrdPath}
          ${guest.config.microvm.storeDisk}
        ''
      );
    };
in
{
  flake.modules = {
    nixos.sandbox = sandbox;
    darwin.sandbox = sandbox;
  };
}
