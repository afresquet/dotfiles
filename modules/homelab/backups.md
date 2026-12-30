# Server backups and recovery

Each sender encrypts its own Borg repositories. The names in the destination
column are also the repository labels for borgmatic commands.

| Sender | Daily start | Destinations and Borg quotas | State |
| --- | --- | --- | --- |
| Pi | 06:00 | mini 100 GB, dad 20 GB | Home Assistant, Zigbee2MQTT, Pi-hole, CouchDB, Grafana |
| Mini | 07:00 | pi 100 GB, dad 25 GB | Media service state, Music Assistant and completed Soft Serve snapshots |
| Dad | 08:00 | mini 50 GB | Home Assistant including configuration, .storage and recorder history |

The Mini stores incoming repositories under `/mnt/hdd/backups/borg`. The Pi
and Dad use `/var/lib/borg`. Each repository has its own Unix account, forced
Borg command and storage quota. Allow headroom for indexes and compaction.
The sender can prune its own archives. Keep an offline copy for protection
against a compromised sender or loss of both locations.

Retention is 7 daily, 4 weekly and 6 monthly archives. Borgmatic checks
repositories weekly and archives monthly. [The source list](backups.nix)
excludes media libraries, downloads, Prometheus and Loki history, and selected
caches. Home Assistant, Grafana, Navidrome, Jellyfin, Sonarr, Radarr and
Prowlarr have separate SQLite dumps. Other application files are copied live,
so there is no single point-in-time snapshot across applications.

## Setup

Allow Tailscale TCP 2222 only for the routes below. Merge any missing grants
into the tailnet policy. No router port forwarding is needed.

```json
[
  { "src": ["100.85.40.30"], "dst": ["100.112.167.16", "tag:dad"], "ip": ["tcp:2222"] },
  { "src": ["100.112.167.16"], "dst": ["100.85.40.30", "tag:dad"], "ip": ["tcp:2222"] },
  { "src": ["tag:dad"], "dst": ["100.112.167.16"], "ip": ["tcp:2222"] }
]
```

Check the addresses in `modules/meta.nix` and Ed25519 host keys in
`secrets/keys.nix` after reinstalling or re-enrolling a machine. Each sender
authenticates with its SSH host key and pins its receivers' host keys.
Preserve the owner's agenix recovery identity and the three encrypted
`secrets/borg-*.age` files separately from the servers. Re-encrypt the same
passphrase for a replacement host before deploying it.

Deploy all three configurations. Check the Mini's HDD is mounted and Soft
Serve has a successful snapshot. Initialize once on each sender, then run
the scheduled job manually and check every destination.

```nu
sudo borgmatic repo-create --encryption repokey-blake2
sudo systemctl start borgmatic.service
sudo borgmatic repo-list
systemctl list-timers borgmatic.timer
```

Export each repository's encrypted key to protected offline storage.
For example, on Dad with the recovery drive mounted at /mnt/recovery, run
`sudo borgmatic key export --repository mini --path /mnt/recovery/dad-to-mini.key`.
Use a distinct filename per route. Never initialize over a missing repository
during recovery. Check mounts, host keys and the destination first.

Grafana alerts on failure or 36 hours without a successful run. Inspect
`journalctl -u borgmatic.service` on the sender. A missing SQLite source
stops the scheduled backup. Gatus on the Mini checks Grafana, Prometheus,
Loki and the Pi's Home Assistant every minute and uses the Mini's Telegram
bot after three failures. It resolves Telegram through Cloudflare DNS.
Check `http get http://127.0.0.1:8088/api/v1/endpoints/statuses` on the Mini.
A whole-site power or internet outage can prevent alerts.

## Restore drill

On Dad, choose a private empty directory with enough free space. Extracting
here leaves the live instance alone. Use the same procedure with the relevant
repository label on any sender.

```nu
let dest = (sudo mktemp -d /var/tmp/restore.XXXXXXXX)
sudo borgmatic extract --repository mini --archive latest --destination $dest
sudo test -s ($dest | path join var/lib/home-assistant/configuration.yaml)
sudo test -d ($dest | path join var/lib/home-assistant/.storage)
sudo test -s ($dest | path join borgmatic/sqlite_databases/localhost/home-assistant)
```

The last file is SQL. Import it into an empty scratch database with SQLite
and check integrity before using it. With sqlite3 installed, run

```nu
let db = ($dest | path join history.db)
let dump = ($dest | path join borgmatic/sqlite_databases/localhost/home-assistant)
sudo sqlite3 $db $".read ($dump)"
sudo sqlite3 $db "PRAGMA integrity_check"
```

Expect `ok`. For an actual recovery stop `podman-home-assistant.service`,
preserve the existing directory for rollback, and restore the extracted
configuration with ownership and modes intact. Put the rebuilt database at
`/var/lib/home-assistant/home-assistant_v2.db` without any old WAL or SHM
files. Start the service and verify integrations and history. Remove scratch
copies securely when finished. They contain plaintext credentials.
