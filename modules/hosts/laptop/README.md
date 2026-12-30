# Lexar NQ790 2 TB in the Mini dock

Keep the old laptop SSD intact until the Patriot installation and backups
are verified. Identify the Lexar by its existing filesystem UUIDs even if
the USB bridge changes the device name.

| Partition | UUID |
| --- | --- |
| EFI | `11D5-C0E9` |
| ext4 root | `a583f695-9f68-445d-b7b2-a4c9e468df3f` |
| swap | `f4255621-4c0b-46d2-9c61-137acab7266b` |

Use the root UUID for read-only inspection. Reformatting normally changes
the filesystem UUID. Record the new one before configuring a permanent mount.
