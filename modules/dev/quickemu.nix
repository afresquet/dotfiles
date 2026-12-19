{ self, ... }:
{
  flake.modules.nixos.quickemu =
    { pkgs, ... }:
    {
      environment.systemPackages = with pkgs; [
        quickemu
        spice-gtk
        qemu
        swtpm
      ];
    };

  flake.modules.nixos.quickemu-usb-passthrough =
    { config, pkgs, ... }:
    {
      imports = with self.modules.nixos; [
        primary-user
        quickemu
      ];

      # SPICE needs the privileged ACL helper to grant the session write access to USB devices.
      virtualisation.spiceUSBRedirection.enable = true;

      # Emulated USB breaks the Xbox GIP handshake. Pass through the isolated
      # Matisse controller, which removes its ports from Linux. Keep input devices
      # on the chipset controller.
      boot.initrd.kernelModules = [
        "vfio_pci"
        "vfio_iommu_type1"
        "vfio"
      ];
      boot.extraModprobeConfig = ''
        options vfio-pci ids=1022:149c
      '';

      # Let the active desktop session open /dev/vfio/* without root. The 045e
      # rule is a fallback for `-device usb-host` on the emulated buses.
      # Packaged as 70-* (before 73-seat-late.rules) so TAG+="uaccess" applies.
      services.udev.packages = [
        (pkgs.writeTextDir "etc/udev/rules.d/70-quickemu-vfio.rules" ''
          SUBSYSTEM=="usb", ATTR{idVendor}=="045e", TAG+="uaccess"
          SUBSYSTEM=="vfio", TAG+="uaccess"
        '')
      ];

      # VFIO pins the guest's entire RAM, so the default 8MB memlock ceiling is far
      # too low and qemu fails to start with "Cannot allocate memory".
      security.pam.loginLimits = [
        {
          domain = config.system.primaryUser;
          type = "hard";
          item = "memlock";
          value = "unlimited";
        }
        {
          domain = config.system.primaryUser;
          type = "soft";
          item = "memlock";
          value = "unlimited";
        }
      ];
    };
}
