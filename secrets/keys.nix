# Public SSH keys — not secret, but kept next to `agenix-rules.nix`.
#
# Two classes of keys:
# - User keys (per-device personal ed25519 pubkeys) — go into
#   `users.users.<>.openssh.authorizedKeys.keys` so each machine can SSH into
#   the others. Also let you edit secrets via `agenix -e` from your user shell.
# - Host keys (each box's `/etc/ssh/ssh_host_ed25519_key.pub`) — go into the
#   agenix recipient list so the system can decrypt at activation.
{
  # User keys
  afresquet = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAICYZ8TDYb7iqWylxbjX0xTc+Ob9m5q9xtQxT+x2jtj+t afresquet";

  alvaroDesktop = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIDHTRDzddRLTvDOW2xY2mRunvH0ues6UOKYhUAP3WY4l afresquet@nixos";
  alvaroLaptop = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKsMkcVXZB5KeX7DbBVLx7rvV3M58ra+JErljehSloJF afresquet@alvaro-laptop";
  alvarosMacMini = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILPHoc0Z8Rikc7w9UDCGQRBvZND9g5VnQKb18X2GAJQW afresquet@mac-mini";
  homeServer = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIC7Uq8d/AuGxFNLdN1Ukyw62JaqVIK8b1bWUcJV0hbIJ afresquet@home-server";
  # Client-only: authorized on every host, but nothing is authorized on it.
  alvaroPhone = "ecdsa-sha2-nistp256 AAAAE2VjZHNhLXNoYTItbmlzdHAyNTYAAAAIbmlzdHAyNTYAAABBBKDL0xpENguv/qT2Pz8OFwBBqm0R9UHiWGO6MUCMSfxqCD8cFuPCEr5FOewueJfb8DtKJ7VYPdmWTkbYzn9DcXY= afresquet@phone";
  # The Rex iOS app's own key, for its ssh:// hosts.
  rexPhone = "ecdsa-sha2-nistp256 AAAAE2VjZHNhLXNoYTItbmlzdHAyNTYAAAAIbmlzdHAyNTYAAABBBOhSiT80xn1ynSGmDyOUpR7gvsO/xmhKJajx249v54oyLknp/xEfgYosx/q5u8pC1iUte0HwrrMpOIDLmuwpb8o= rex@iPhone";

  # Host keys — contents of /etc/ssh/ssh_host_ed25519_key.pub on each box.
  alvaroDesktopHost = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIDN3fAAWJ0exzIxDA/Gwu9erAqXMbsCfG7CUEmytEyIL root@nixos";
  alvaroLaptopHost = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIJVARisSHq5IBG8KSsvc/Y/mK5zqeDx6T8U42UeucTa/ root@nixos";
  alvarosMacMiniHost = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKmN5zXL7GZE3xyEb8x7HZbkgIPwfYU9XJJbCNzalU5l";
  homeServerHost = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIIuuks01ZK/bEG97kAtPtnNqqgoSkl3vE177nSr3NX2U root@Home-Server";
  # Generated before the install and copied in by nixos-anywhere
  # (--extra-files), so the first boot can already decrypt its secrets.
  dadServerHost = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIHZaIydr4cFWkbyYyTO/3ZM0E2esMb7rRNdLv3RBm6Qq root@Dad-Server";
}
