# dotfiles

Nix flake for every machine I use: two NixOS desktops, a Raspberry Pi
home server, Dad’s headless NixOS server, a headless Mac mini and a work
MacBook. Both Macs run nix-darwin.

| Host | Platform | System config | Home config |
|------|----------|---------------|-------------|
| `Alvaro-Desktop` | NixOS, x86_64 | `nixosConfigurations.Alvaro-Desktop` | `homeConfigurations."afresquet@Alvaro-Desktop"` |
| `Alvaro-Laptop` (Framework 13) | NixOS, x86_64 | `nixosConfigurations.Alvaro-Laptop` | `homeConfigurations."afresquet@Alvaro-Laptop"` |
| `Home-Server` (Raspberry Pi 5) | NixOS, aarch64 | `nixosConfigurations.Home-Server` | `homeConfigurations."pi@Home-Server"` |
| `Dad-Server` | NixOS, x86_64 | `nixosConfigurations.Dad-Server` | None (system only) |
| `Alvaros-Mac-mini` | nix-darwin, aarch64 | `darwinConfigurations.Alvaros-Mac-mini` | `homeConfigurations."afresquet@Alvaros-Mac-mini"` |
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
  integration aspects of their own (`monitoring-telegram`).
- `modules/roles/` holds aspects that group others: `nixos.base`,
  `nixos.desktop`, `nixos.server` (the Pi's infrastructure), `darwin.base`
  (both Macs), `homeManager.base` (every home, the Pi included),
  `homeManager.desktop` (every graphical home) and
  `homeManager.linux-desktop` (Hyprland).
- `modules/hosts/<host>/<host>.nix` builds a machine's system and home
  configurations from aspects and sets what is particular to it; its
  hardware config and other files sit next to it in the same folder.
- `modules/meta.nix` holds values shared across files (tailnet suffix,
  wallpaper, SSH public keys).
- The Pi's services contribute to each other through
  `reverseProxy.services`, `dashboard.services`, `monitoring.exporters` and
  `monitoring.dashboards`. The Mac's monitoring reads the Pi's evaluated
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
configuration. `nix run .#iets -- build .#checks` also runs the six regression
checks for the agents, checkout sync, upgrade gate, backups and monitoring.

## Unattended updates

The checkout sync timer only fast-forwards a clean `main` tracking
`origin/main`. Resolve divergent history manually. The weekly dependency
update must still be based on the tested tip of `main` when it publishes.
If the branch moves, run the workflow again against the new tip.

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

Keep `~/.fuck_data_brokers` when migrating the machine. It tracks which
brokers have already received requests. For a fresh installation, run
`fuck-data-brokers setup` with the Proton mailbox marked reply-only and
the addresses known to brokers listed separately. Configure Proton Mail
Bridge with `fuck-data-brokers setup --mail bridge` using its local ports
and exported PEM certificate. Run `fuck-data-brokers setup --simplelogin auto`
to use a separate alias for each broker.
