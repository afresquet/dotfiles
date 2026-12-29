{
  afresquet = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAICYZ8TDYb7iqWylxbjX0xTc+Ob9m5q9xtQxT+x2jtj+t afresquet";

  alvaroDesktop = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIDHTRDzddRLTvDOW2xY2mRunvH0ues6UOKYhUAP3WY4l afresquet@nixos";
  alvaroLaptop = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKsMkcVXZB5KeX7DbBVLx7rvV3M58ra+JErljehSloJF afresquet@alvaro-laptop";
  alvarosMacMini = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILPHoc0Z8Rikc7w9UDCGQRBvZND9g5VnQKb18X2GAJQW afresquet@mac-mini";
  jorgeMacBook = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIHWw7Uv4ey612hXrBk5yNNDIjmnfQqFUv9YUX9CcHTqk jorgefresquet@MBP-de-Jorge";
  homeServer = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIC7Uq8d/AuGxFNLdN1Ukyw62JaqVIK8b1bWUcJV0hbIJ afresquet@home-server";
  # Client-only: authorized on every host, but nothing is authorized on it.
  alvaroPhone = "ecdsa-sha2-nistp256 AAAAE2VjZHNhLXNoYTItbmlzdHAyNTYAAAAIbmlzdHAyNTYAAABBBKDL0xpENguv/qT2Pz8OFwBBqm0R9UHiWGO6MUCMSfxqCD8cFuPCEr5FOewueJfb8DtKJ7VYPdmWTkbYzn9DcXY= afresquet@phone";
  rexPhone = "ecdsa-sha2-nistp256 AAAAE2VjZHNhLXNoYTItbmlzdHAyNTYAAAAIbmlzdHAyNTYAAABBBOhSiT80xn1ynSGmDyOUpR7gvsO/xmhKJajx249v54oyLknp/xEfgYosx/q5u8pC1iUte0HwrrMpOIDLmuwpb8o= rex@iPhone";

  # Host keys — contents of /etc/ssh/ssh_host_ed25519_key.pub on each box.
  alvaroDesktopHost = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIDN3fAAWJ0exzIxDA/Gwu9erAqXMbsCfG7CUEmytEyIL root@nixos";
  alvaroLaptopHost = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIJVARisSHq5IBG8KSsvc/Y/mK5zqeDx6T8U42UeucTa/ root@nixos";
  alvarosMacMiniHost = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIHqmxBzi8XL1Wa/5tqHmn0643vrbEiBP+NYrmMNaltYH root@Alvaros-Mac-mini";
  homeServerHost = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIIuuks01ZK/bEG97kAtPtnNqqgoSkl3vE177nSr3NX2U root@Home-Server";
  # Generated before the install and copied in by nixos-anywhere
  # (--extra-files), so the first boot can already decrypt its secrets.
  dadServerHost = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIHZaIydr4cFWkbyYyTO/3ZM0E2esMb7rRNdLv3RBm6Qq root@Dad-Server";
}
