# dotfiles

Nix flake for every machine I use: two NixOS desktops, a Raspberry Pi
home server, Dad’s headless NixOS server, a headless Mac mini and a work
MacBook. The Mini runs Aurora NixOS and the MacBook runs nix-darwin.

| Host | Platform | System config | Home config |
|------|----------|---------------|-------------|
| `Alvaro-Desktop` | NixOS, x86_64 | `nixosConfigurations.Alvaro-Desktop` | `homeConfigurations."afresquet@Alvaro-Desktop"` |
| `Alvaro-Laptop` (Framework 13) | NixOS, x86_64 | `nixosConfigurations.Alvaro-Laptop` | `homeConfigurations."afresquet@Alvaro-Laptop"` |
| `Home-Server` (Raspberry Pi 5) | NixOS, aarch64 | `nixosConfigurations.Home-Server` | `homeConfigurations."pi@Home-Server"` |
| `Dad-Server` | NixOS, x86_64 | `nixosConfigurations.Dad-Server` | None (system only) |
| `Alvaros-Mac-mini` | Aurora NixOS, aarch64 | `nixosConfigurations.Alvaros-Mac-mini` | `homeConfigurations."afresquet@Alvaros-Mac-mini"` |
| `mac-afresquet` (work MacBook) | nix-darwin, aarch64 | `darwinConfigurations.mac-afresquet` | `homeConfigurations."alvaro.fresquet@mac-afresquet"` |

## Layout

The flake is [dendritic](https://github.com/mightyiam/dendritic): every
`.nix` file under `modules/` is a flake-parts module, loaded by import-tree,
and `flake.nix` only lists inputs.

- Directories group aspects by purpose: `nix/`, `system/`, `desktop/`,
  `terminal/`, `cli/`, `dev/`, `ai/`, `apps/`, `gaming/`, `homelab/`.
- Each file is an *aspect*: one concern (Tailscale, Hyprland, the issue
  agent) publishing a module per platform it touches as
  `flake.modules.{nixos,darwin,homeManager}.<name>`. There are no enable
  options: a machine has an aspect because its configuration imports it.
  Aspects import what they depend on; optional pairings are small
  integration aspects of their own (`monitoring-server-telegram`).
- `modules/roles/` groups shared aspects into `nixos.core` (all NixOS hosts),
  `nixos.base` (adds LAN discovery, Bluetooth and managed Tailscale),
  `nixos.desktop`, `nixos.server` (the Pi's infrastructure), `darwin.base`
  (work MacBook), `homeManager.base` (every home, the Pi included),
  `homeManager.desktop` (every graphical home) and
  `homeManager.linux-desktop` (Hyprland).
- `modules/hosts/<host>/<host>.nix` builds a machine's system and home
  configurations from aspects and sets what is particular to it; its
  hardware config and other files sit next to it in the same folder.
- `modules/meta.nix` holds values shared across files (tailnet suffix,
  wallpaper, SSH public keys).
- The Pi and Mini contribute services through
  `reverseProxy.services`, `dashboard.services`, `monitoring.exporters` and
  `monitoring.dashboards`. The Mini's monitoring reads the Pi's evaluated
  config (`piConfig`) to build its Prometheus and Grafana provisioning.
- `pkgs/` are custom packages exposed as `packages.<system>` and through the
  `additions` overlay; `overlays/` holds patches to nixpkgs packages, each of
  which is tied to the version it patches so it gets removed (most throw once
  the pinned version moves).
- `secrets/` is agenix: `keys.nix` lists the public keys, `agenix-rules.nix`
  says which keys decrypt which secret.

`AGENTS.md` covers adding an aspect, giving a host one, and sharing values.

## Rebuilding

The `nh` aliases from `modules/nix/nh.nix`, run from anywhere:

| Alias | Runs |
|-------|------|
| `noss` / `nost` / `nosb` | `nh os switch` / `test` / `boot` |
| `nossl`, `nhmsl`, ... | the same against the local checkout |
| `ndws` | `nh darwin switch` |
| `nhms` | `nh home switch` |
| `nca` | `nh clean all` |

The aliases build GitHub's main; the ones ending in `l` build the checkout in
`~/dotfiles`, to try a change before pushing it. The Pi's SD image is built by the GitHub workflow in
`.github/workflows/build-home-server.yml`; `modules/hosts/home-server/README.md` is
the post-install checklist for its services.

## Secrets

```sh
cd secrets
agenix -e <name>.age
```

New secrets get an entry in `agenix-rules.nix` first, then `git add -N` so the
flake sees the file. Host keys come from `/etc/ssh/ssh_host_ed25519_key.pub`
on each box.

## Checks

`nix fmt` formats with nixfmt, shfmt and friends; `nix flake check` also runs
statix, deadnix, shellcheck and actionlint (via treefmt-nix) and evaluates every
configuration. `nix run .#iets -- build .#checks` also runs regression
checks for the agents, hosts, checkout sync, upgrade gate, backups and monitoring.

## Unattended updates

The checkout sync timer only fast-forwards a clean `main` tracking
`origin/main`. Resolve divergent history manually. The weekly dependency
update must still be based on the tested tip of `main` when it publishes.
If the branch moves, run the workflow again against the new tip.

## Mac mini

[Alvaros-Mac-mini](modules/hosts/mac-mini/mac-mini.nix) runs headless Aurora
NixOS. Its boot configuration uses the installed disk UUIDs and Aurora's
pinned kernel and firmware. Like the Pi, the Mini checks the published flake
lock hourly from 02:00 through 05:00 local time. If the kernel, kernel modules
or initrd change, NixOS can schedule a reboot between 02:00 and 06:00.
Home Manager checks every four hours.

The Mini and Pi use the shared dotfiles Cachix cache for builds from
GitHub Actions. The Mini hosts the tailnet-only Attic cache for FHS builds.
Its external ext4 disk holds Attic chunks, Git snapshots, downloads and media.
Keep downloads and media on the same filesystem for hardlink imports.

The Pi terminates TLS and runs Homepage. It proxies the Mini's media and
Attic hostnames over Tailscale to a Caddy listener restricted to the Pi.
Existing Git SSH, Navidrome and Jellyfin clients can keep the Pi's address.
For direct LAN streaming use the Mini on ports 4533 and 8096.

The firewall restricts remote access to Prometheus, Loki and Grafana to the
tailnet. The Pi proxies Prometheus and Grafana over HTTPS.
Grafana reads its encryption key from `/var/lib/grafana/secret-key`
and routes alerts to Telegram. Back up the key with the database.
Manage planned downtime with Grafana silences that match the affected
instance labels.

The [GitHub dispatcher](modules/ai/github-agent/README.md#first-deploy)
and Funnel run as system services. Telegram and Obsidian LiveSync run
under the primary user's systemd manager with lingering enabled. LiveSync
requires `~/Obsidian/Alvaro/.obsidian` and both `db` and `settings.json`
under `~/.local/share/livesync`. Keep one Telegram poller per bot.

## Coding agents

Set `meta.agent` in `modules/meta.nix` to `claude`, `codex` or `antigravity`.
Apply the system for GitHub and the home configuration for Telegram.
[GitHub setup](modules/ai/github-agent/README.md#credentials-and-switching-agents)
covers the separate daemon login and per-service overrides.

Telegram uses your normal account on each host. Sign in there using `agy
login --no-browser` or `codex login --device-auth`. Send `/status` to check
the selected bridge and `/new` to reset its conversation. Claude uses its
native channel and interactive login.

The Telegram bridge stores pending messages, unsent replies and conversation
IDs in a private SQLite file in the session directory. A restart during an
agent turn reports the interruption so you can check what ran before retrying.

## Data broker setup on the Mac mini

The `data-brokers` account owns `/var/lib/data-brokers/.fuck_data_brokers`.
Back up the request history to prevent duplicate deletion requests.
The timer runs every 15 minutes and can send real email. Stop the timer
and let any active run finish before changing accounts or credentials.

Check that `data-brokers-firewall.service` is active. As `data-brokers`,
initialize `pass` with a dedicated passwordless GPG key and run
`protonmail-bridge --cli` to log in. Anyone with access to this account
or a copy of both the key and store can unlock Bridge. Keep backups encrypted.
Confirm loopback IMAP on 1143 and SMTP on 1025. Use the PEM certificate
exported by this Bridge. Update the Bridge credentials and
rotate the SimpleLogin token in `secrets/data-brokers.age` on a trusted
desktop, then deploy. Systemd loads credentials from root-owned agenix files.

Start `protonmail-bridge.service` and verify its certificate and both
logins after an unattended reboot before starting `data-brokers.timer`.

For a fresh installation, run as `data-brokers`
`fuck-data-brokers setup` with the Proton mailbox marked reply-only and
the addresses known to brokers listed separately. Configure Proton Mail
Bridge with `fuck-data-brokers setup --mail bridge` using its local ports
and exported PEM certificate. Run `fuck-data-brokers setup --simplelogin auto`
to use a separate alias for each broker.
