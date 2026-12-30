# Home-Server: post-rebuild manual setup

Everything in this host's Nix config gets you to "services running, ports
firewalled, secrets decrypted, reverse proxy serving." Each app on top of that
manages its own state in its own database, so a few things have to be clicked
through in the web UIs the first time. This file is the checklist.

All hostnames below assume you're hitting them from a Tailscale-connected
device, with Pi-hole acting as the tailnet DNS.

## 0. Hosts and disk

The Pi runs DNS, Caddy, Homepage, home automation,
Prometheus, Grafana and Loki.
The Mini runs Nixflix, Music Assistant, the Mullvad namespace, Attic and Soft Serve.
Run the media, VPN and Git commands below on the Mini. Keep the Pi's
Tailscale address in `meta.piAddress` current if it is re-enrolled.

The Mini mounts the Toshiba ext4 disk at `/mnt/hdd` by UUID. When replacing
it, update the UUID and the SMART device in `mac-mini.nix`. Preserve the
numeric owners, media group 169 and hardlinks. Check the mount before
starting any writers. Keep Attic's database and its chunk store together
when restoring a backup.

### Deploying from the Mini

The Mini's Nix daemon signs new local builds with `/etc/nix/signing-key.sec`
(root-owned, mode 0600). Keep the key outside the checkout and Nix store.
After reinstalling the Mini, restore the key before switching. Compare the
public output of this command with the signing key in `home-server.nix`.

```nu
sudo sh -c 'nix key convert-secret-to-public < /etc/nix/signing-key.sec'
```

For initial setup or a key rotation, run both commands from the Mini.
The Pi builds its own configuration once to install the public key.
This also builds any local packages that predate signing on the Mini.

```nu
nh os switch ~/dotfiles
nh os switch ~/dotfiles -H Home-Server --build-host pi@home-server --target-host pi@home-server
```

For subsequent deployments, omit `--build-host` to build on the Mini.
Use `test` for a temporary activation or `switch` to persist it.

```nu
nh os test ~/dotfiles -H Home-Server --target-host pi@home-server
```

## 1. agenix secrets

Edit each from the dotfiles repo (`EDITOR` is set to Helix via home-manager):

```sh
cd ~/dotfiles/secrets
agenix -e <name>.age
```

| Secret                          | Content                                                    |
|---------------------------------|------------------------------------------------------------|
| `tailscale-auth.age`            | tailscale auth key (`tskey-auth-...`)                      |
| `home-assistant-llat.age` | Raw Home Assistant long-lived token for Prometheus |
| `grafana-password.age` | Raw Grafana admin password for `export-grafana-dashboard` on the Pi |
| `pihole-webpassword.age`        | `FTLCONF_webserver_api_password=YOUR_PASSWORD`             |
| `qbittorrent-webuipw.age`       | the PBKDF2 hash *only* (see qBittorrent section below)     |
| `mullvad-wg.age`                | full Mullvad WireGuard config (`[Interface]` + `[Peer]`). **Override `DNS = 10.64.0.1` with `DNS = 1.1.1.1`** — Mullvad's own DNS sinkholes torrent indexers to `127.0.0.1`. See VPN namespace section below. |
| `aurral-api-key.age`, `aurral-password.age` | Aurral's API key (any random string of 32+ characters) and its admin password (§10) |
| `cloudflare-dns.age`             | `CLOUDFLARE_DNS_API_TOKEN=...`: a Cloudflare API token with Zone → DNS → Edit on `afresquet.com`, for the `*.home.afresquet.com` certificate (DNS challenge, so nothing is exposed publicly). |
| `sonarr-api-key.age`, `radarr-api-key.age`, `prowlarr-api-key.age`, `seerr-api-key.age` | any random string per app (`random chars --length 32`): nixflix sets it as the app's API key, and Homepage (`homepage-api-keys.age`) and the exporters must use the same |
| `bazarr-api-key.age` | Bazarr's API key: the one it uses now (Settings → General), which `homepage-api-keys.age` holds a copy of |
| `bazarr-opensubtitles-password.age`, `bazarr-subdl-api-key.age` | Bazarr's OpenSubtitles.com password (user `afresquet`) and subdl API key (§8) |
| `arr-password.age`              | the *arr apps' login password (user `afresquet`)           |
| `rutracker-password.age`        | Prowlarr's RuTracker.org password (user `das313`)          |
| `qbittorrent-password.age`      | the qBittorrent WebUI password in plain text, which the *arr apps log in with |
| `jellyfin-api-key.age`          | a key of nixflix's own, any random string                |
| `jellyfin-admin-password.age`   | Alvaro's Jellyfin password                                 |
| `navidrome-password.age`        | Navidrome's admin password (user `afresquet`)              |
| `slskd-password.age`, `slskd-api-key.age`, `soulseek-password.age` | slskd's web password, its API key (any random string), the Soulseek account's password (§11) |

After creating any new `.age` file: `git add` it so the flake can see it, then
`nixos-rebuild switch`.

### Grafana

Grafana starts only when `/var/lib/grafana/secret-key` exists. On a fresh
Pi with an empty Grafana database, create a private key and start Grafana.

```nu
sudo -u grafana sh -c 'set -C; umask 077; head -c 32 /dev/urandom | base64 > /var/lib/grafana/secret-key'
sudo systemctl start grafana
```

Sign in at [Grafana](https://grafana.home.afresquet.com) as `admin` and
set the password to the value in `grafana-password.age`. Use the same
value for `HOMEPAGE_VAR_GRAFANA_PASSWORD` in `homepage-api-keys.age`.
Back up and restore the key together with the Grafana database.

## 2. Tailscale tailnet DNS

In the [Tailscale admin console](https://login.tailscale.com/admin/dns):

- **DNS → Nameservers → Add nameserver → Custom**: the Pi's tailscale IP
  (find with `tailscale ip -4` on the Pi — currently `100.85.40.30`)
- Toggle **Override local DNS** on

This makes all tailnet clients route DNS through Pi-hole. The
`pihole.home.afresquet.com`, `home-assistant.home.afresquet.com`, etc. records are generated
declaratively via `FTLCONF_dns_hosts`, so no Pi-hole UI clicking needed.

Services are served over HTTPS at `<service>.home.afresquet.com` (the dashboard
also at `home.afresquet.com`) with a Let's Encrypt wildcard certificate. Pi-hole
points these names at the Pi's tailnet IP. Jellyfin also has a public DNS
record for guests using the Mini directly over Tailscale.

### Sharing Jellyfin

Guests can use `https://alvaros-mac-mini.tail606ad7.ts.net` with MagicDNS
enabled in their tailnet. Use the full name for a shared machine. Caddy
requests this certificate from tailscaled, so keep HTTPS certificates
enabled in the Mini's tailnet. Both names use the same TCP 443 grant.
The public Cloudflare record in step 3 is only needed for guests using
`jellyfin.home.afresquet.com`.

1. Before deploying, re-encrypt the existing Cloudflare token for the Mini
   as well as the Pi. On a machine with the owner's SSH identity and the
   updated rules, run these Nushell commands with agenix 0.18.

   ```nu
   cd ~/dotfiles/secrets
   with-env {EDITOR: ":"} { agenix -e cloudflare-dns.age }
   agenix -c
   ```

   Include the updated ciphertext with the rules in the deployment. The
   Mini needs the zone's DNS edit token to renew its own single-host
   certificate. Keep the Pi's wildcard certificate on the Pi.
2. On the Mini, run `nh os switch ~/dotfiles` with the updated checkout.
   From a tailnet device, verify the Mini directly, bypassing Pi-hole.
   Wait for ACME issuance if the certificate is still self-signed.

   ```nu
   curl -fsS https://alvaros-mac-mini.tail606ad7.ts.net/health
   curl -fsS --resolve jellyfin.home.afresquet.com:443:100.112.167.16 https://jellyfin.home.afresquet.com/health
   ```

3. In Cloudflare's afresquet.com zone add a **DNS only** A record for
   `jellyfin.home` pointing at `100.112.167.16`. Keep Pi-hole unchanged.
   Check the address after re-enrolling the Mini. No router port forwards
   are needed.
4. Append this grant using the guest's Tailscale login and the existing
   `mac-mini` host alias. Verify that the alias points to the Mini's current
   Tailscale IPv4 address. Check for broader grants that include shared users.

   ```json
   { "src": ["relative@example.com"], "dst": ["mac-mini"], "ip": ["tcp:443"] }
   ```

   Share the Mini from Tailscale's Machines page. A full tailnet invitation
   would give the guest the broad `autogroup:member` grant.
5. Give the guest a separate non-admin Jellyfin account limited to the
   intended libraries. From their device verify that
   their chosen HTTPS address works and direct connections to
   the Mini on ports 8096 and 18081 fail. If DNS fails, check whether their
   resolver filters Tailscale addresses or their tailnet remapped the IP.

## 3. Router (Livebox 7)

- Admin UI: `http://192.168.1.1` → Advanced settings → DHCP → Static leases
- Add a reservation for the Pi's wired MAC (`ip -br link show eth0` on Pi).
- Pick an IP outside the dynamic DHCP pool.

## 4. Pi-hole

Reachable as `https://pihole.home.afresquet.com/admin/`.

- Login password is whatever's in `pihole-webpassword.age`.
- No other config required — DNS records, upstreams, listening mode all
  declarative in `modules/homelab/pihole.nix`.

## 5. Home Assistant

URL: `https://home-assistant.home.afresquet.com/`

1. First-run wizard: create admin user, pick location/timezone.
2. Skip integration prompts — set those up later.
3. For a fresh install, open HA directly on the Pi's LAN address at port
   8123. In **Settings → System → Network → HTTP**, enable **Trust
   X-Forwarded-For** and add `127.0.0.1` to **Trusted proxies** for Caddy.
   Confirm the settings and verify access through the HTTPS URL above.

### Presence

Configure a Private BLE Device tracker for each iPhone in HA. Keep their keys in HA.
Install Bermuda BLE Trilateration through Marketplace and keep its 30-second
tracker timeout. In **Settings → People**, assign only
`device_tracker.alvaros_iphone_ble_bermuda_tracker` to Alvaro and only
`device_tracker.irynas_iphone_ble_bermuda_tracker` to Iryna. Leave Apple Watch
location trackers disabled. Shared automations wait three minutes after both
phones leave.

The original app or native BLE assignments are backed up in
`.storage/person.before_bermuda` when both Bermuda phone trackers are enabled.
For older Bermuda setups, the one-time phone-only migration saves
`.storage/person.before_phone_only` before replacing Alvaro's combined tracker
and optional Watch GPS assignment. Other profiles and previous backups stay intact.

### Guest mode and the indoor camera

Tap **Guest mode** on Our home to count guests as present. This survives
restarts. The tree and Dune Weaver follow their usual occupied routines.
Neither person's location changes. Turn it off when guests leave. The
three-minute departure delay still applies. BLE detects devices, so
enable guest mode for anyone staying without a tracked device.

### Camera power

Eufy and Furbo video and controls are available whenever the cameras have
power. Until smart plugs are installed, both cameras can stay on at home.
Pair each plug in HA and assign its **switch entity ID**:

- `switch.eufy_camera_power` for the dining room Eufy
- `switch.furbo_camera_power` for the living room Furbo

Each power tile appears when its switch reports on or off. Missing plugs
are skipped. The automation turns available plugs on after both people
have been away for three minutes with guest mode off. It turns them off
on arrival or when guest mode makes the home occupied. Unknown presence
leaves power unchanged. A manual toggle on the plug or in HA holds until
the next confirmed occupancy change. HA remembers each plug separately
across restarts and checks for missed changes when the plug reconnects.

The one-time migration saves `.storage/lovelace.dashboard_house.before_camera_power`
before removing the old visibility rules and test buttons. The unused
`timer.furbo_test` helper may be deleted through HA after migration.
Keep the Furbo dashboard card in HA backups.

### Furbo 360

Keep ha-furbo, its login and dashboard edits in HA. Include the HA configuration
in encrypted HA backups and keep the recovery key separately. The Pi manages
the rootless bridge. HA backups do not cover the Pi's agenix file or the
renewable session in `~/.local/share/ha-furbo/data`. Pair again after a
fresh Pi install.

1. In a private terminal run `cd ~/dotfiles/secrets` and
   `agenix -e furbo-bridge.age`. Enter one JSON object in the editor only.
   Use your Furbo login and a new 40-character random alphanumeric bridge token from a password
   manager. Keep that bridge token for HA.

   ```json
   {"email":"Furbo email","password":"Furbo password","token":"bridge token"}
   ```

2. Make the encrypted file visible to the flake and test the Pi configuration.
   Keep the encrypted file with the dotfiles for recovery.

   ```nu
   git add -N furbo-bridge.age
   cd ~/dotfiles
   sudo nixos-rebuild test --flake .#Home-Server
   systemctl --user daemon-reload
   ```

3. If the earlier manual unit is installed, run
   `systemctl --user disable --now furbo-bridge.service`. Run
   `furbo-bridge pair` and enter any emailed code at the hidden prompt.
   The first run builds the pinned bridge locally if needed and requires
   internet access. Successful pairing starts `furbo.service`.
4. In **Settings → Devices & services → Furbo → Configure**, turn off pet
   calendar polling for the cancelled plan. Enter `http://127.0.0.1:8791`
   and the bridge token. Leave the stream URL blank, save, reopen Configure
   and save the suggested RTSP URL. Treat that URL as a password.

The bridge runs independently of occupancy. Existing secrets still work.
Remove the old `ha` field and revoke the old HA token if dedicated to the
bridge after verifying the upgrade. Existing installations need
`systemctl --user daemon-reload` and `systemctl --user restart furbo.service`
after testing the updated system to load the new bridge code.

Run `furbo-bridge route` during playback to read the current SDK session.
LAN indicates a local connection, P2P a peer connection and relay a
relayed connection. Cloud login is still required on all three paths.

This only controls the Pi bridge. Furbo firmware and direct cloud access
remain independent. The bridge saves no footage.
Stop it with `systemctl --user stop furbo.service` before pairing again.
Restart the service after rotating the agenix secret.

### Sonos

Speakers send event updates back to HA on TCP port 1400 via the Pi's wired
interface (`end0`). If HA has fallen back to polling, reload Sonos under
**Settings → Devices & services** after applying the firewall change.
Check for a listener with `ss -ltn 'sport = :1400'` and confirm that changing
the volume in the Sonos app updates HA promptly.

### Dashboard and HomeKit

**Our home** lives in HA storage. Edit it in the app. No UI data is
exported to Git. On a fresh install, create an empty dashboard with URL
`dashboard-house`, then paste `home-assistant/dashboard.yaml` into its raw
configuration editor. The file is a recovery copy, so back up HA storage
to retain subsequent changes.

Open **Energy costs** in the sidebar and tap **Rate** to enter the electricity price
in €/kWh. HA restores this helper after a restart. Zero means unset.
The current rate applies to every period, including yesterday and the
month to date. The totals exclude fixed charges. Missing readings are skipped.
Devices are ranked by their share of measured usage. Partial totals show the
number of reporting devices. If all readings are
missing the total stays unavailable. The first restart replaces the old header summary
with Today and This month tiles at the top of Our home. Tap either tile
for the device breakdown. HA storage retains a backup of the previous
dashboard. Subsequent UI edits are preserved.

Energy costs and the Our home totals automatically include switched devices
with matching `sensor.<name>_energy_today`, `_energy_yesterday` and
`_energy_month` sensors. All three must be energy sensors on the same HA
device. One set per device is counted. New compatible plugs appear without a
restart. HA's built-in Energy dashboard has its own device list.

For other meters add an entry to `extra_meters` in
`home-assistant/energy.jinja` with `name`, `today` and `month`.
An explicit meter takes precedence over discovery on the same device.
Use either the appliance or its plug to avoid double counting. The dashboard
accepts Wh, kWh and MWh. For a cumulative energy sensor, create daily and
monthly Utility Meter helpers in HA and use their entity IDs for `today`
and `month`. Omit `yesterday` to read the daily meter's `last_period`
attribute. For watts, create an Integral helper first to convert power to
energy. Avoid counting component power as whole-machine consumption.

Both HomeKit bridges use `home-assistant/homekit-entities.json`. To get a
stable fingerprint without publishing a device address, substitute the
entity ID below and add the resulting string to the JSON list. Apply the
NixOS configuration after changing the list. After a Zigbee rename restart
the container service so it resolves the new entity ID.

```nu
open --raw /var/lib/home-assistant/.storage/core.entity_registry | from json | get data.entities | where entity_id == switch.christmas_tree | each { |e| [$e.platform ($e.entity_id | split row '.' | first) $e.unique_id] | str join '.' | hash sha256 }
```

HA will not adopt existing UI bridges on the same ports. Back up HA and
record Apple Home assignments first. Migrate one bridge at a time by
removing the old bridge from Apple Home and its UI entry from HA, restarting
HA and pairing the YAML bridge. Verify accessories before repeating for
the other home. Alvaro uses 21064 and Iryna uses 21065.

## 6. qBittorrent

URL: `https://torrent.home.afresquet.com/`

First-time password bootstrap (only needed for the very first run, or if you
ever wipe `qbittorrent-webuipw.age`):

1. Get the temp password from the journal:

   ```sh
   journalctl -u qbittorrent.service | grep -i 'temporary password'
   ```

2. Log in with `admin` + temp password.
3. **Tools → Options → Web UI → Authentication**: set your real password, save.
4. Read the resulting PBKDF2 hash from the on-disk config:

   ```sh
   sudo grep 'Password_PBKDF2' /var/lib/qBittorrent/qBittorrent/config/qBittorrent.conf
   ```

   You'll see something like:
   `WebUI\Password_PBKDF2="@ByteArray(salt:hash)"`.
5. `agenix -e ~/dotfiles/secrets/qbittorrent-webuipw.age` and paste **only** the
   content between `@ByteArray(` and `)` — *not* the `@ByteArray(...)` wrapper
   or the surrounding quotes. One line, no trailing newline.
6. `nixos-rebuild switch && sudo systemctl restart qbittorrent.service`.

From now on the password persists across rebuilds — the wrapper module
substitutes the agenix-decrypted hash into `qBittorrent.conf` at start.

Everything else (save path, seeding limits, host header validation, WG
interface binding) is declarative in `modules/homelab/qbittorrent.nix`.

`Session\InterfaceAddress`, the Mullvad-assigned IP of the WireGuard tunnel, is
read from `wg0` every time the service starts, so rotating the WG key needs
nothing here. Without this binding, qBittorrent silently picks the wrong
interface and DHT/peer traffic doesn't go through Mullvad.

The login applies to everyone coming through `torrent.home.afresquet.com`: Caddy is a
trusted reverse proxy, so qBittorrent judges those requests by the client's
address. Only what dials it straight from the host over the VPN bridge (the
Prometheus exporter, the *arr apps) skips it.

## 7. The media stack (nixflix)

Sonarr, Radarr, Prowlarr, qBittorrent, Jellyfin, Jellyseerr, Navidrome, Aurral
and slskd run through [nixflix](https://github.com/kiriwalawren/nixflix)
(`modules/homelab/nixflix.nix` and the aspects that enable its parts). Its
setup units (`sonarr-rootfolders`, `prowlarr-indexers`, `jellyfin-libraries`,
...) configure each app through its API on every start, from the Nix config:

- logins and API keys (the secrets in §1),
- root folders (`/mnt/hdd/media/{tv,movies}`), the qBittorrent download
  client (category `sonarr` / `radarr` / `prowlarr`, saving under
  `/mnt/hdd/downloads/torrent/<category>`), media management, delay profiles,
- Prowlarr's indexers (`modules/homelab/arr.nix`) and its apps,
- Jellyfin's libraries (Shows, Movies, Music, Books) and admin user,
- Jellyseerr's Jellyfin, Sonarr and Radarr connections (requesting in
  HD-1080p).

**It is authoritative.** A root folder, download client, indexer, Prowlarr
app, delay profile or *Connect* notification added in a UI and missing from
the Nix config is deleted on the next start: add it in Nix instead. Quality
profiles, the rest of the settings and the libraries' contents stay the
apps' own.

| App        | URL                                        |
|------------|--------------------------------------------|
| Sonarr     | `https://sonarr.home.afresquet.com/`       |
| Radarr     | `https://radarr.home.afresquet.com/`       |
| Prowlarr   | `https://prowlarr.home.afresquet.com/`     |
| Jellyfin   | `https://jellyfin.home.afresquet.com/` (or `http://<Mini's LAN IP>:8096/` for TVs and phones on the LAN) |
| Jellyseerr | `https://jellyseerr.home.afresquet.com/`   |

The *arr apps log in as `afresquet` with `arr-password`. A setup unit that
fails shows in `systemctl --failed`; its journal says which API call.

Jellyfin users other than the admin (and their passwords) are managed in its
UI; nixflix only creates declared users that are missing. Plugins too: it
removes only the ones it installed itself.

### Request loop

```
Jellyseerr → Sonarr/Radarr → Prowlarr → indexer → qBittorrent
  → /mnt/hdd/downloads/torrent/<category> → *arr hardlinks to /mnt/hdd/media/...
  → Jellyfin picks up via real-time monitoring
```

## 8. Bazarr

URL: `https://bazarr.home.afresquet.com/`

Not part of nixflix; `services.bazarr.settings` in `modules/homelab/arr.nix`
declares its API key, the Sonarr, Radarr and Jellyfin connections (Jellyfin
rescans an item when its subtitles change) and the subtitle providers with
their accounts (`bazarr-*.age`, §1). Those settings override `config.yaml` at
every start, so change them in Nix; the UI shows them but loses edits on
restart.

Set up in its UI, once:

1. Default login: `admin` / `admin` — **change immediately** in
   Settings → General.
2. **Settings → Languages**: the language profiles and the default profile
   for new series and movies (Bazarr keeps them in its database).
3. **Settings → Subtitles**: adaptive searching and the rest of the search
   behaviour.

## 9. Navidrome

URL: `https://navidrome.home.afresquet.com/`

Subsonic-compatible streaming server on Aurral's library (§10),
`/mnt/hdd/media/music`, through nixflix. The admin, `afresquet`, logs in with
`navidrome-password` (only set when nixflix has to create the user). The
scanner picks new files up by itself; watch it with
`journalctl -u navidrome -f`. Aurral's Flow downloads (`_flows/`) are kept
out of it (§10).

Subsonic clients (DSub, play:Sub, Symfonium, Substreamer, Tempo, etc.):
server `https://navidrome.home.afresquet.com`, your admin credentials. At
home, without Tailscale: `http://<Mini's LAN IP>:4533`.

## 10. Aurral

URL: `https://aurral.home.afresquet.com/`

Music discovery and requests, through nixflix (`modules/homelab/aurral.nix`).
Nixflix wires it to Prowlarr and slskd, creates the admin login (`afresquet`,
`aurral-password`) and serves its library, `/mnt/hdd/media/music/`, from
Navidrome and Jellyfin. Aurral owns that folder: it renames and deletes what
is in it, so put music there through Aurral only.

Set up in its UI, once: the discovery sources (connect ListenBrainz with your
username and token) and the Flows, scheduled playlists that download their own
tracks through slskd and rotate. Those downloads go to `_flows/`, which a
`.ndignore` and a `.ignore` keep out of Navidrome and Jellyfin: Flows are
played in Aurral, and a track kept with "Add to library" shows up in both.

## 11. slskd

URL: `https://slskd.home.afresquet.com/`

Soulseek client used as Aurral's download backend (§10) and reachable manually
for ad-hoc searches, through nixflix. Runs in the **wg VPN namespace** with the
rest of the downloads, so peer traffic exits via Mullvad. Same Mullvad caveat
applies as for torrenting: no inbound port forwarding, so peer connectivity
is outbound-initiated only — fewer peers, but transfers still work.

Everything is declared in `modules/homelab/slskd.nix`: the Soulseek account
(`valaxor`, `soulseek-password`), the web login (`afresquet`,
`slskd-password`) and the API key Aurral uses (`slskd-api-key`). It shares the music library. State is
in `/var/lib/slskd/`, downloads in `/mnt/hdd/downloads/slskd/complete/` and
`/mnt/hdd/downloads/slskd/incomplete/`.

## 12. Music Assistant

URL: `https://music-assistant.home.afresquet.com/`

Music Assistant plays the Navidrome library (§9) on the Sonos speakers.
The container uses the Mini's host network and stores its state in
`/var/lib/music-assistant/`. The LAN URL is `http://<Mini's LAN IP>:8095`.
Use the Mini's wired LAN address for the stream server so speakers can
reach it on port 8097.

1. Create the admin account on first visit.
2. Settings → Music → add **Open Subsonic** with URL `http://127.0.0.1`, port
   `4533`, your Navidrome login. Add the **Subsonic Scrobble** plugin too, so
   plays reach Navidrome and from there Aurral's recommendations.
3. Enable **Sonos** and **AirPlay** for automatic speaker discovery on `end0`.
4. In Music Assistant, point the **Home Assistant** plugin at
   `https://home-assistant.home.afresquet.com`.
5. In Home Assistant on the Pi, add **Music Assistant** under Settings →
   Devices & services using `http://<Mini's LAN IP>:8095`.

## VPN namespace (Mullvad WireGuard via `vpn-confinement`)

qBittorrent and slskd (nixflix confines its download clients) run inside a
Linux network namespace named `wg` whose only egress is a Mullvad WireGuard
tunnel. Everything else, the *arr apps and Prowlarr included (nixflix's
default, as TRaSH recommends), runs in the default (host) namespace and is
unaffected. Prowlarr reaches the indexer sites through Pi-hole, whose
upstream is 1.1.1.1, so the ISP's DNS poisoning doesn't apply.

The namespace has its own iptables (default-DROP INPUT, kill switch — if the
tunnel drops, namespaced services lose internet rather than leaking through
the host's interface). vpn-confinement creates a bridge `wg-br` between the
default and `wg` namespaces, with these well-known addresses:

| Address          | Where                                                    |
|------------------|----------------------------------------------------------|
| `192.168.15.1`   | Namespace-side end of the bridge (services in `wg` bind here for callers from the host) |
| `192.168.15.5`   | Host-side end of the bridge (services on the host expose here for callers in the namespace) |
| `10.x.x.x`       | The Mullvad-assigned WG IP, applied to `wg0` inside the namespace |

### Cross-namespace addressing rules

| From → To                                              | Use                       |
|--------------------------------------------------------|---------------------------|
| Host service → namespaced service (e.g. Sonarr → qBittorrent) | `192.168.15.1:<port>` |
| Namespaced service → host service (only replies get out) | `192.168.15.5:<port>` |
| Within the host (e.g. Prowlarr → Sonarr)               | `127.0.0.1:<port>`        |

Whenever a service refuses connections with "Connection refused (localhost:X)",
think about which side of the namespace each end of the connection lives on.
Almost every wiring bug we hit came from using `127.0.0.1` when the two ends
are in different namespaces.

### DNS

The namespace ignores Pi-hole and the host's resolv.conf. It uses what's in
the `[Interface]` `DNS = ...` field of the Mullvad WG config. **That MUST be a
non-filtering resolver — `1.1.1.1` is what we use.** Mullvad's default
`10.64.0.1` actively sinkholes torrent-indexer hostnames (returns `127.0.0.1`),
which causes silent failures like `ERR_CONNECTION_REFUSED` from Prowlarr's indexers.

### nscd is disabled host-wide for this reason

`services.nscd.enable = false` in the host config. Without that, glibc lookups
from any process — including ones inside the namespace — go through the host's
nsncd daemon, which resolves using the host's resolv.conf (the Livebox, which
ISP-poisons torrent sites). Disabling nscd makes each process do its own NSS
lookups in its own namespace.

The VPN-confined units (qBittorrent, slskd, the WireGuard exporter) have `InaccessiblePaths=/run/nscd`
in their hardening config (an assumption
that nscd is always enabled). To satisfy systemd's mount-namespacing, we
create an empty `/run/nscd` via `systemd.tmpfiles.rules`. Don't remove that
rule.

### qBittorrent interface binding (subtle but essential)

qBittorrent inside the namespace doesn't auto-bind to `wg0` — it picks
`veth-wg` (alphabetically first non-loopback), which would send torrent
traffic out the bridge rather than through Mullvad. Three keys in
`serverConfig.BitTorrent.Session` force binding to `wg0`:

```nix
Interface = "wg0";
InterfaceName = "wg0";
InterfaceAddress = "WG_INTERFACE_ADDRESS_PLACEHOLDER";
```

All three are required; setting only `InterfaceName` causes qBittorrent to
silently bind to nothing. The placeholder is replaced at service start with
the address `wg0` has, the Mullvad-assigned IP from the WG config's
`Address = ...` line.

### Firewall openings

Two places where the firewall is opened for cross-namespace traffic. All
declarative:

- **`vpnNamespaces.wg.portMappings`** (nixflix adds one per confined
  service, `vpn.nix` the WireGuard exporter's): opens each web UI on the
  namespace's side of the bridge, which is how Caddy, dialing the namespace address,
  reaches them. The DNAT rule each mapping also adds on the host matches any
  interface, but the namespace only routes replies to the bridge subnet, so a
  LAN or tailnet client hitting those ports directly gets no answer.
- **`nixflix.vpn.allowed{TCP,UDP}Ports`** (in `qbittorrent.nix`, `slskd.nix`):
  accepts inbound on `6881` TCP+UDP and `50300` TCP on `wg0` so DHT replies don't get dropped by the
  namespace's default-DROP INPUT after conntrack expires.

## Notes / gotchas

- **Hardlink ownership**: qBittorrent runs with `UMask=0002` so new files are
  `0664`. Combined with the `2775 root:media` perms on `/mnt/hdd/downloads`,
  this lets the *arr users (in the `media` group) hardlink into
  `/mnt/hdd/media/*` without tripping the kernel's `fs.protected_hardlinks`
  check. Don't change qBittorrent's UMask back to defaults or hardlinks will
  silently fall back to copies.
- **Seeding policy**: 1.0 ratio OR 48h, then **pause** the torrent (not remove).
  Declared in `qbittorrent.nix`. *arr removes the paused torrents via API once
  import completes (each *arr's "Remove Completed Downloads" toggle). Pause
  rather than remove keeps *arr's database consistent — removing behind its
  back triggers a health-check warning.
- **API keys**: declared (agenix, §1) for everything nixflix and Bazarr run,
  which wires the apps together with them.
- **`home-server` (bare hostname)**: aliased on the Pi-hole vhost in caddy so
  Tailscale MagicDNS users have a path in even when subdomain DNS isn't working
  yet. Don't remove that alias.
- **Tailscale health-check warning** ("Tailscale can't reach the configured DNS
  servers"): cosmetic. The home-server *is* the tailnet DNS (Pi-hole), so when
  the daemon health-checks the configured DNS by querying `100.85.40.30` over
  the tunnel, the request loops back to itself and the health check fails. It
  doesn't affect tailnet clients. Ignore.
- **Mullvad has no port forwarding** (removed in 2023). Torrenting still works
  via DHT and tracker-introduced peers, but no incoming connections from
  internet peers. Means slightly fewer peers per torrent — not noticeable in
  practice for well-seeded content. AirVPN/ProtonVPN still do port forwarding
  if it ever becomes a real bottleneck.
- **VPN exit reputation**: torrent sites blacklist popular Mullvad exit IPs
  (Netherlands especially). Sweden tends to work best in our experience. To
  swap: regenerate the WG config on Mullvad's site for a different country,
  paste into `agenix -e mullvad-wg.age` (run in `secrets/`), **keep `DNS = 1.1.1.1`**, then
  `nixos-rebuild switch && sudo systemctl restart wg.service`. If the Mullvad
  *server* changes the Mullvad *exit IP* changes too, but **your WG `Address`
  stays the same** (it's per-key, not per-server) — so `qbittorrent.nix`'s
  hardcoded `InterfaceAddress` doesn't need updating unless you rotate keys.

## Git server

Use `ssh://alvaros-mac-mini:23231/<repo>` for Git remotes over Tailscale.

The Mini's daily `git-server-backup` timer briefly stops Soft Serve while it copies
the repositories and database to `/mnt/hdd/backups/git-server`. It restarts
the service before running SQLite integrity checks and `git fsck`. A failed
verification leaves `latest` pointing to the previous snapshot. Check
`journalctl -u git-server-backup` for failures. Snapshots share unchanged
files through hard links, so copy a snapshot before doing any repair work.
