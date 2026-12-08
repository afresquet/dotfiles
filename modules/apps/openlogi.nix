{
  flake.modules.nixos.openlogi =
    { pkgs, ... }:
    {
      environment.systemPackages = [ pkgs.openlogi ];

      # Packaged as 70-openlogi.rules (before systemd's 73-seat-late.rules) so
      # TAG+="uaccess" grants active-session ACLs instead of permanently
      # handing /dev/uinput and Logitech event nodes to one user. uinput stays
      # group-root writable for bluetoothd (AVRCP buttons without CAP_DAC_OVERRIDE).
      services.udev.packages = [
        (pkgs.writeTextDir "etc/udev/rules.d/70-openlogi.rules" ''
          KERNEL=="hidraw*", ATTRS{idVendor}=="046d", TAG+="uaccess"
          KERNEL=="hidraw*", KERNELS=="0005:046D:*", TAG+="uaccess"
          SUBSYSTEM=="input", KERNEL=="event*", ATTRS{idVendor}=="046d", TAG+="uaccess"
          SUBSYSTEM=="input", KERNEL=="event*", KERNELS=="0005:046D:*", TAG+="uaccess"
          KERNEL=="uinput", GROUP="root", MODE="0660", TAG+="uaccess", OPTIONS+="static_node=uinput"
        '')
      ];
    };
}
