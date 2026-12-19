# AGENTS.md

Guidance for AI agents working in this repository. It is a Nix flake that
configures six machines: two NixOS desktops, a Raspberry Pi home server,
Dad’s NixOS server (no home config), a Mac mini and a work MacBook, both on nix-darwin. `README.md` has the
host table and layout overview; this file is about how to change things
without breaking them.

## Ground rules

- Never run `sudo`, `nixos-rebuild`, `darwin-rebuild`, `home-manager switch`
  or the `nh` aliases. Prepare the change, verify it evaluates, then hand the
  user the command to run. The same goes for anything over SSH to another
  host: give the command, don't run it.
- Never commit or push unless asked. Don't `git add` for real either; use
  `git add -N <file>` (intent-to-add) so Nix can see a new file during
  evaluation.
- Commands you hand to the user are for nushell: `out+err>` instead of
  `2>&1`, `$env.FOO` instead of `$FOO`.
- Don't run `nix flake update`. Pinned versions are load-bearing: several
  overlays and assertions are tied to exact package versions on purpose.
  `.github/workflows/flake-update.yml` updates the lock weekly (or on
  demand) and commits it only once `check.yml` and `build.yml` pass on it;
  failures open a "Flake update failed" issue. It first runs
  `nix run .#update-pins`, which rewrites the versions that have no lockable
  source (`overlays/claude-code/manifest.json`, `modules/homelab/hacs.json`,
  `modules/homelab/monitoring/dashboards/grafana-com.json`); don't run it
  either unless asked. `check.yml` runs on every
  push and tracks evaluation warnings in an "Evaluation warnings" issue;
  `build.yml` builds the configurations whose derivation a push to main
  changes (pushing them to Cachix); on a PR it waits for approval of the
  `build` environment.
- Run `nix fmt` after editing Nix files. Before reporting any change done,
  run the full `nix run .#iets -- build .#checks` suite on the final tree.
  All regression tests, configuration evaluations and lint checks must pass.
  Report the pass count and any failures or skipped checks.

## Regression tests

- For a bug fix, add a test that reproduces the failure and passes with the
  fix. For new or changed behavior, add or update tests for the expected
  outcome and relevant failure paths. If a case requires live hardware or
  credentials, test what can be simulated and report what remains unverified.
- Extend the relevant suite in `tests/` or `modules/flake/tests.nix`. Register
  new suites under `checks` so both iets and CI run them. Use temporary
  repositories, fixtures and mocks to keep tests offline and isolated.
- Targeted runs are useful during development. For the final run, verify
  that every suite declared in `modules/flake/tests.nix` appears in the
  output. A missing suite is a failed verification even if iets exits zero.
  Never skip, remove or weaken a check just to get a passing run.

## Verifying a change

Evaluate, don't build. Every host can be evaluated from a Mac or a Linux box;
nothing needs the target hardware.

```sh
nix fmt
nix run .#iets -- build .#checks
```

Locally, build the checks with [iets](https://github.com/numtide/iets), a
Rust Nix evaluator: about 4 s against 80 s for `nix flake check`, and a
fraction of a second when nothing they read changed (it caches by the files
an evaluation reads). CI keeps `nix flake check` on real Nix, so iets is only
the fast loop; if the two ever disagree, trust Nix. iets walks `.#checks` as
`nix-build` does, skipping attribute names outside
`[A-Za-z_][A-Za-z0-9-_+]*`, which is why check names carry no `@` or `.`;
make sure it reports as many built as there are checks.

The regression checks cover the GitHub agent, Telegram bridge, checkout
sync, upgrade gate, backups and monitoring.
The checks run the formatters and linters (nixfmt, statix, deadnix,
shellcheck, shfmt, actionlint) and evaluate every configuration, NixOS,
nix-darwin and home-manager alike, through one `eval-<kind>-<name>` check per
configuration (`modules/flake/checks.nix`), so a change is checked against
every machine it can reach: `homeManager.base` is shared by all five home
configs including the headless Pi, and the Mac mini's system config evaluates
the Pi's whole NixOS config through `piConfig`. They don't build them. Shell
scripts written in Nix use `writeShellApplication`, whose build runs
shellcheck; build one that you change
(`nix build --no-link <its drvPath>^out`). Inspect a single option or a
configuration's derivation with `iets eval`, which takes the same
installables as `nix eval` (fall back to `nix eval` if its answer looks off):

```sh
nix run .#iets -- eval --json .#nixosConfigurations.Home-Server.config.networking.hostName
nix run .#iets -- eval --raw .#nixosConfigurations.Home-Server.config.system.build.toplevel.drvPath
nix run .#iets -- eval --raw '.#homeConfigurations."pi@Home-Server".activationPackage.drvPath'
```

A change that shouldn't alter what a machine runs (moving files, splitting an
aspect, changing who imports what) should leave its derivation paths
unchanged: record them before, compare after. When they differ, compare with
`nix run nixpkgs#nix-diff -- <old>.drv <new>.drv` (iets can't evaluate an
older revision, so record the old paths, with `iets eval`, before editing).
The module system merges
list options in import order, so moving an import can reorder
`environment.systemPackages` or `home.packages` (harmless unless two packages
ship the same file) or the lines of a generated shell config (where order can
matter).

If evaluation fails with "Path ... is not tracked by Git", the file is new:
`git add -N` it.

## Layout

The flake is dendritic: `flake.nix` only declares inputs and hands every
`.nix` file under `modules/` to flake-parts through import-tree. Each of those
files is a flake-parts module. import-tree only loads `.nix` files, so data
(dashboards, YAML, CSS, the runbook) sits next to the module that uses it
under its plain name. The one exception is `hardware-configuration.nix`:
`flake.nix` excludes it with `import-tree.matchNot`, because it is a plain
NixOS module kept verbatim from `nixos-generate-config` (treefmt skips it too)
that its host file imports as `./hardware-configuration.nix`. Directories group aspects by purpose and mean nothing to Nix; moving a
file only matters for its relative paths (`../../secrets/...`) and for the
order list options merge in.

```
flake.nix               inputs; outputs = mkFlake (import-tree ./modules)
modules/
  flake/                the frame: systems, flake.modules (keyed), formatter,
                        checks, packages + overlays, apps, darwinConfigurations
  meta.nix              flake-level values any file can read (tailnet,
                        wallpaper, SSH public keys)
  roles/                aspects that are sets of other aspects:
                        nixos.{base,desktop,server}, darwin.base,
                        homeManager.{base,desktop,linux-desktop}
  hosts/<host>/         one folder per machine: <host>.nix (its system and
                        home configurations), hardware-configuration.nix,
                        the Pi's Home Assistant YAML and runbook (README.md)
  aspects, one concern per file whatever platforms it spans, grouped by
  purpose:
  nix/                  managing the machines themselves: auto-upgrade,
                        dotfiles-sync, nh, agenix, allowed-unfree, nix-settings
  system/               OS plumbing: boot, locale, network, audio, bluetooth,
                        printing, fonts, ssh, tailscale, primary-user, ...
  desktop/              the graphical session: Stylix, SDDM, Waybar, rofi,
                        swaync, hyprlock, ...
    hyprland/           the compositor and its integrations with the
                        session's tools (<tool>-hyprland)
  terminal/             terminal emulators, shells, prompt, multiplexer
  cli/                  command-line tools
  dev/                  development: git, editors, containers, VMs
  ai/                   coding agents, their skills, the Telegram and GitHub
                        agents
  apps/                 GUI applications
  gaming/               games, launchers, streaming
  homelab/              the Pi's services and the monitoring stack
pkgs/                   custom packages -> packages.<system>, `additions`
overlays/               patches to nixpkgs packages -> `modifications`
secrets/                agenix: keys.nix (public keys), agenix-rules.nix, *.age
```

## Aspects

An aspect is one concern (Tailscale, the GitHub agent, Hyprland) in one file,
which publishes a module for each platform it touches through flake-parts'
`flake.modules.<class>.<name>`, class `nixos`, `darwin` or `homeManager`:

```nix
# modules/dev/docker.nix
{ self, ... }:
{
  flake.modules.nixos.docker =
    { config, ... }:
    {
      imports = [ self.modules.nixos.primary-user ];

      config = {
        virtualisation.docker.enable = true;

        users.extraGroups.docker.members = [ config.system.primaryUser ];
      };
    };
}
```

- **No enable options.** Importing an aspect is what turns it on. Options are
  for real choices a host makes (`autoUpgrade.dates`, `hyprlock.fingerprint`,
  `waybar.laptop`), not for switching the aspect itself.
- **Adding an aspect**: create the file in the directory for its purpose, publish
  `flake.modules.<class>.<name>`, `git add -N` it. Nothing registers it; it
  stays unused until something imports it.
- **Giving a host an aspect**: add it to the host's `imports` in
  `modules/hosts/<host>/<host>.nix` (they are written inside
  `with self.modules.<class>; [ ... ]`, so just its name), or to a role in
  `modules/roles/` when every host of that role should have it.
- **Import as often as you like.** `modules/flake/flake-parts.nix` declares
  `flake.modules` itself (flake-parts' own `flakeModules.modules`, at the
  pinned revision, leaves the module `key` as a TODO) and publishes every
  aspect with `key = "flake.modules.<class>.<name>"`, so the module system
  evaluates an aspect once however many roles, aspects and hosts import it.
  Aspect files never set a `key`.
- **Dependencies**: an aspect imports what it needs or is always used with.
  `hyprland` imports the terminal, browser, lock screen, OSD, notification
  centre and clipboard history its keybinds drive; `waybar`
  imports `swaync` and `wlogout`, `swaync` imports `wlogout`; Pi services
  import `caddy` and `dashboard` to contribute to them; qbittorrent and
  slskd import `vpn` (they only ever run confined), the media aspects
  import `nixflix`, aurral imports `slskd` and arr imports `qbittorrent`.
- **Compositor-specific parts** of a desktop tool are an integration (below)
  in `modules/desktop/hyprland/`, `<tool>-hyprland.nix`, so the tool works
  under any compositor and `hyprland` knows only what its keybinds launch.
  `swaync-hyprland` (night light, screenshot), `wlogout-hyprland` (centering
  on the focused output) and `waybar-hyprland` (workspaces, submap, layout)
  each import their tool and `hyprland`; the `linux-desktop` role imports
  them. Nothing imports an integration back: an import cycle never finishes
  evaluating.
- **Optional integrations** are their own small aspect that imports both
  sides and wires them together, and a host includes it. No aspect checks
  whether another is present (no `options ? x`, no
  `config.services.x.enable` guards): `monitoring-telegram` imports
  `monitoring` and `agent-telegram` and routes Grafana alerts to Telegram.
- **One aspect, several files**: a big aspect can be split; every file that
  defines `flake.modules.<class>.<name>` adds to the same aspect (see
  monitoring).
- **Values an aspect's platforms share** go in the file's `let` (the
  tailscale options module, the GitHub agent's webhook path, the Helix settings
  that also build the `hx` package).
- **Platform**: in home-manager, test `pkgs.stdenv.hostPlatform.isLinux` /
  `isDarwin` inside `config` (`lib.mkIf`), never to choose `imports`.
- **Coding agents**: the modules that run one unattended (`agent-telegram`,
  `github-agent`) take it by name (their `agent` option, default
  `meta.agent`) from the `agents` registry (`modules/ai/agents/`), and nothing
  in them names an agent. Each agent's own aspect (`claude.nix`, `codex.nix`,
  `antigravity-cli.nix`) adds its entry, `agents.<name>`: in home-manager how
  it answers Telegram, in darwin its package, credentials, default model,
  confinement and transcript format. `sessions.py` in the registry builds the
  command for a session of any of them. A new agent is its aspect's entry
  plus a session function, and the modules import its aspect.
- **Unfree packages**: import `self.modules.<class>.allowed-unfree` and
  append the package name to `allowedUnfree` instead of setting
  `allowUnfree`. A NixOS host passes its list to its home config as
  `nixosAllowedUnfree`, since standalone home-manager instantiates its own
  nixpkgs.
- **The machine's user** is `config.system.primaryUser` in NixOS and darwin
  modules (on NixOS, import `self.modules.nixos.primary-user`, which declares
  it), and `config.home.username` / `config.home.homeDirectory` in
  home-manager. The checkout is `"${config.home.homeDirectory}/dotfiles"`.
  Don't hardcode `/home/<user>`.
- Prefer the upstream module (`programs.*`, `services.*`) over installing a
  package and writing config by hand. Prefer `lib.getExe` / `lib.getExe'`
  over `${pkg}/bin/name`, and take another program's package from its module
  (`config.programs.ghostty.package`) instead of naming it twice.
- Theming reads from Stylix: `config.stylix.fonts.monospace.name`,
  `config.lib.stylix.colors`, `config.stylix.icons.dark`. Don't repeat font or
  colour names as literals.

### Roles

`modules/roles/` holds aspects whose job is importing others:

| Aspect | Imports | Used by |
|--------|---------|---------|
| `nixos.base` | allowed-unfree, primary-user, auto-upgrade, cachix, nh, nix-settings, avahi, bluetooth, locale, network, nushell, rex, ssh, tailscale; the overlays | every NixOS host |
| `nixos.desktop` | `base`, GUI programs, gaming, audio, SDDM, Hyprland, ... | desktop, laptop |
| `nixos.server` | `base`, pihole, caddy, dashboard, monitoring | the Pi (its apps are listed in its host file) |
| `darwin.base` | Determinate Nix and its shared settings, cachix, nushell, rex (the app, a Homebrew cask), the overlays, stateVersion and platform | both Macs |
| `homeManager.base` | terminal tooling, shells, dotfiles-sync | every home, the Pi included |
| `homeManager.desktop` | `base`, Stylix, alacritty, kitty, insomnia | every graphical home, Macs included |
| `homeManager.linux-desktop` | `desktop`, Hyprland and its programs, auto-upgrade | desktop, laptop |

`darwin.base` holds only what both Macs actually run: Tailscale,
auto-upgrade, the Telegram bot and agenix secrets are the Mac mini's, listed
in its host file; the work MacBook is updated by hand.

### Hosts

`modules/hosts/<host>/<host>.nix` defines `flake.nixosConfigurations.<host>` (or
`darwinConfigurations`) and `flake.homeConfigurations."<user>@<host>"`
directly with `nixpkgs.lib.nixosSystem` (`nixos-raspberrypi.lib.nixosSystem`
for the Pi), `nix-darwin.lib.darwinSystem` and
`home-manager.lib.homeManagerConfiguration`. There are no `specialArgs`:
modules get `inputs` and `self` from the file they are written in. Each
configuration is one inline module that imports its aspects and sets what is
particular to the machine:

- system: `networking.hostName`, `system.primaryUser`, the user's
  description and authorized keys, hardware;
- home: `home.username`, `autoUpgrade.configuration` (its own
  `homeConfigurations` name, which the upgrade timer switches to),
  `agentTelegram.hostName`, `hyprland.monitors` and workspace placement.

A NixOS desktop's home config takes the system's `pkgs` (for its overlays) and
its `allowedUnfree`; the Pi's and the Macs' home configs import nixpkgs with
the two overlays themselves (the Pi's system is on stable nixpkgs, its home on
unstable).

### Sharing values

- **Between the platforms of one aspect**: the file's `let`.
- **Between aspects and hosts**: an option in `modules/meta.nix`, read as
  `config.meta.<name>` from the flake-parts `config` the file receives. Bind
  it in the file's `let` (`inherit (config) meta;`), because a module's own
  `config` argument shadows it. Today: `meta.user` (login and display name),
  `meta.tailnet` (MagicDNS suffix),
  `meta.macMiniAddress` (for Dad-Server without MagicDNS),
  `meta.repo` (the GitHub flake nh and auto-upgrade use), `meta.agent` (the
  default coding agent of the Telegram session and the GitHub agent), `meta.keyboard`
  (XKB settings SDDM and Hyprland use), `meta.font`, `meta.ports` (the Mac mini's monitoring daemons), `meta.wallpaper`,
  `meta.keys`.
- **Between aspects of one configuration**: the aspect that owns a value
  publishes it as a `readOnly` option, and the reader imports that aspect
  (`vpn.namespace` and `vpn.address`, `slskd.downloadsDir`, `navidrome.port`).
  A value only its own file uses is a `let` binding, not an option.
- **Between configurations**: through `self`. The Mac mini's monitoring
  reads `self.nixosConfigurations.Home-Server.config` as `piConfig`; NixOS
  hosts' home configs read their system's `allowedUnfree`.

### Pi services talk to each other through options

The Pi's service aspects contribute to each other instead of knowing each
other's internals:

| Option | Declared in | What it does |
|--------|-------------|--------------|
| `reverseProxy.services.<name>` | `nixos.caddy` | Caddy vhost + blackbox probe URL |
| `dashboard.services.<name>` | `nixos.dashboard` | Homepage tile and widget |
| `monitoring.exporters.<name>` | `nixos.monitoring-options` | Prometheus scrape job + firewall hole |
| `monitoring.dashboards.<name>` | `nixos.monitoring-options` | Grafana dashboard provisioning |

A contributor imports the aspect that declares the option
(`self.modules.nixos.caddy`, `self.modules.nixos.dashboard`) or, for
monitoring, `self.modules.nixos.monitoring-options` (just the
`monitoring.exporters` / `monitoring.dashboards` declarations), never the
monitoring aspect itself: that one runs the node exporter, Alloy
and the firewall holes, and imports caddy and dashboard. A service's metrics
are part of the service: it always runs its exporter and declares its
`monitoring.exporters` / `monitoring.dashboards` entries, unconditionally,
like its vhost; the monitoring aspect (in the `server` role) and the Mac
mini consume them. The Mac mini builds its Prometheus and Grafana
provisioning from the Pi's evaluated options, so a new exporter or dashboard
is a one-file change on the Pi side. A dashboard is either a `json` path (a
file under `monitoring/dashboards/`, or one in the exporter package's `src`
so it matches the version that runs) or a grafana.com `id`; a new `id` needs
`nix run .#update-pins` (ask the user) to pin its revision.

The media stack (the *arr apps, qBittorrent, Jellyfin, Jellyseerr, Navidrome,
slskd and the Mullvad namespace) runs through nixflix: those aspects import
`self.modules.nixos.nixflix` and set their part of `nixflix.*`. Nixflix
configures the apps through their APIs and deletes what isn't declared (root
folders, download clients, indexers, notifications), so such settings belong
in Nix, not the apps' UIs.

Containers import `self.modules.nixos.podman`, which runs them under podman
and auto-updates every one from its registry tag, so images must be fully
qualified (`docker.io/...`).

The monitoring aspect itself is spread over `modules/homelab/monitoring/`:
several files define `flake.modules.nixos.monitoring` or
`flake.modules.darwin.monitoring`, and the definitions merge into one
aspect. `monitoring.nix` holds the shared options, the Caddy/dashboard
entries and firewall (nixos) and the agenix secrets, `piConfig` and
activation dirs (darwin); `exporters.nix` and `alloy.nix` add the Pi's
exporters and log shipping; `prometheus.nix`, `grafana.nix` and `loki.nix`
the Mac mini's daemons; `options.nix` is the separate `monitoring-options`
aspect; `dashboards/` holds the JSON that services point at.

### Workspaces

Hyprland named workspaces are declared once in `hyprland.workspaces` (icon +
`extraRules`) in `modules/desktop/hyprland/workspaces.nix`; Waybar icons and workspace
rules derive from it. Hosts set `hyprland.monitors` and per-monitor rules
through `hyprland.workspaces.<name>.extraRules`. Keybinds and launch commands
live in the `bind` section of `keybinds.nix`.

### Overlays and version pins

Overlays in `overlays/` patch a specific nixpkgs version and `throw` with a
reminder when the version changes; some aspects carry an `assertions` entry
that fires when an upstream fix lands (see `rex.nix`, `attic.nix`,
`avahi.nix`). When one of these fires after a flake update, do what the
message says (check upstream, then remove the patch or assertion);
don't silence it.

`nixos-raspberrypi` and `hyprland` deliberately don't follow `nixpkgs` so
their binary caches hit.
The Pi's system runs the stable nixpkgs `nixos-raspberrypi` pins while its home
config uses unstable (stable lacks claude-code, hunk).

## Secrets

`secrets/agenix-rules.nix` maps each `.age` file to the public keys that can
decrypt it (the user key plus the host key of every machine that needs it).
Adding a secret: add the rule, `agenix -e <name>.age` from `secrets/` (user runs
this), `git add -N`, reference it as `age.secrets.<name>.file` in the aspect
or host that needs it. Never print or commit decrypted contents. `keys.nix`
holds public keys only; aspects and hosts read them as `config.meta.keys`.

## Platform notes

- nix-darwin runs only its fixed activation slots. Custom
  `system.activationScripts.<name>` entries are silently ignored; append to
  `postActivation.text` with `lib.mkAfter`.
- launchd daemons that run Nix store binaries wrap `ProgramArguments` in
  `/bin/sh -c '/bin/wait4path "$0" && exec "$0" "$@"'` because `/nix` mounts
  late at boot. Copy the pattern from `modules/homelab/monitoring/{prometheus,grafana,loki}.nix`.
- Apps that only ship as a signed macOS bundle are Homebrew casks: the aspect
  imports `self.modules.darwin.homebrew` and appends to `homebrew.casks`.
  Homebrew itself is installed by hand and updated on every activation.
- The Mac mini is headless; changes to it are applied over Screen Sharing or
  SSH by the user. The system-wide `programs.nh` (with its cleanup timer) is
  NixOS-only; every home also has `nh` as a home-manager
  package.
- Home-manager is standalone everywhere (not the NixOS module). It
  instantiates nixpkgs itself, which is why NixOS and home-manager keep
  separate unfree lists.
- Nushell is every machine's login shell (`nixos.nushell`; on the Macs
  `darwin.nushell` only lists it in /etc/shells and the user ran `chsh`,
  because nix-darwin sets shells only for `knownUsers`). Nothing hands off
  from bash or zsh: Rex starts the login shell in its panes and resumes
  programs through it, which an exec'ing startup file breaks. Ghostty uses
  `ssh-env`, not `ssh-terminfo`, whose remote script is POSIX shell.
- `modules/hosts/home-server/README.md` is the post-install runbook for the
  Pi's services, including the VPN namespace addressing rules. Read it before
  changing a Pi service aspect that touches networking.

## Style

- nixfmt formatting (`nix fmt`), no `with lib;` or `with pkgs;` at file scope,
  `inherit` where statix suggests it, no unused lambda arguments.
- Write compactly; nixfmt keeps whatever layout it is given. Argument sets go
  on one line (`{ lib, config, pkgs, ... }:`) and nixfmt expands them where
  its rules require. No blank line right after an opening `{`/`[`/`(` or
  right before its closing one; blank lines only separate groups. A module
  that declares no options puts its config at top level, without a
  `config = { … }` wrapper. A set with a single key is written as a path
  (`options.pihole = { … }`, `home.packages = [ … ]`), but several keys stay
  grouped under their common prefix rather than repeated as dotted paths.
- Commit messages are short lowercase summaries (`hyprland keybinds`,
  `flake update`), no attribution trailers.

### Comments

- Add a comment only when it helps the next reader make a decision the code
  alone can't explain. Useful examples include an ordering dependency, a
  security boundary, or the failure a workaround prevents.
- Keep it short and next to the relevant code. Include a version, hardware
  detail or upstream issue only when it helps diagnose the problem or tells
  the reader when the workaround can be removed.
- Skip narration, headings that repeat names, change history and incidental
  examples. Keep setup instructions in the relevant README or runbook.
- Review nearby comments whenever you change code. Remove redundant ones,
  correct stale explanations and preserve tool directives and safety warnings.
