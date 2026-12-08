{ self, ... }:
{
  flake.modules.nixos.quickemu =
    { pkgs, ... }:
    {
      # Bundles qemu, swtpm (Windows 11 TPM) and spice-gtk (`spicy`, the viewer
      # that does USB redirection without needing root or udev rules).
      # spice-gtk is exposed separately so `spicy` can reattach to a VM that is
      # already running, e.g. `spicy -h 127.0.0.1 -p <spice_port>`.
      # qemu and swtpm are also exposed directly so a VM can be driven by hand
      # without quickemu: quickemu keeps its copies private, so `qemu-system-x86_64`
      # and the OVMF firmware under share/qemu are otherwise not on PATH.
      environment.systemPackages = with pkgs; [
        quickemu
        spice-gtk
        qemu
        swtpm
      ];
    };

  # Hands the desktop's Matisse USB controller to VMs via VFIO. No host imports
  # it: it takes the controller away from the host entirely, so it is only
  # worth importing while a guest actually needs real USB hardware.
  flake.modules.nixos.quickemu-usb-passthrough =
    { config, pkgs, ... }:
    {
      imports = with self.modules.nixos; [
        primary-user
        quickemu
      ];

      # SPICE USB redirection needs `spice-client-glib-usb-acl-helper` to be setuid,
      # otherwise spicy fails with "Error setting facl: Operation not permitted" —
      # /dev/bus/usb nodes are root:root 0664 and passthrough needs write access.
      virtualisation.spiceUSBRedirection.enable = true;

      # Dedicate the Matisse USB controller (0e:00.3, alone in IOMMU group 21) to
      # VMs via VFIO. Emulated USB cannot carry the Xbox GIP protocol — the pad
      # enumerates in Windows but never completes its handshake, so no input device
      # is created — and passing real hardware through is the only thing that works.
      #
      # This removes the controller from Linux entirely: only its own ports (usb3,
      # usb4) are affected. Keyboard, mouse, Bluetooth and AURA are on the chipset
      # controller at 01:00.0 and are untouched. Exactly one device matches this ID.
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
