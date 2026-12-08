# The GitHub agent: a GitHub App that works on issues and PRs labelled
# `agent` in every repo it's installed on. Its webhook reaches this Mac through
# Tailscale Funnel; the dispatcher (github_agent.py) runs as the `agent` user,
# keeps the repos it works on under its own home, asks on the thread when the
# request isn't clear, posts its plan on an issue and opens a PR once the
# issue is labelled `agent:plan-approved`. README.md is the runbook.
{
  inputs,
  self,
  config,
  ...
}:
let
  inherit (config) meta;
  user = "agent";
  home = "/Users/${user}";
  stateDir = "${home}/state";
  # The dispatcher listens here on localhost; the Funnel forwards to it.
  port = 9871;
  funnelPort = 8443;
  funnelPath = "/github-webhook";
in
{
  flake.modules.darwin.github-agent =
    {
      lib,
      config,
      pkgs,
      ...
    }:
    let
      cfg = config.githubAgent;
      secrets = config.age.secrets;
      ca = "${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt";

      # What the agents' shell commands find. nix comes from Determinate's
      # profile, so it's the daemon's own version.
      tools =
        with pkgs;
        [
          bashInteractive
          coreutils
          curl
          diffutils
          fd
          findutils
          gawk
          git
          gnugrep
          gnused
          gnutar
          gzip
          jq
          ripgrep
        ]
        ++ cfg.packages;
      path = "${lib.makeBinPath tools}:/nix/var/nix/profiles/default/bin:/usr/bin:/bin:/usr/sbin:/sbin";

      # The coding agent both sessions run, from the agents module, which
      # knows what each one takes; nothing here depends on which it is.
      agent = config.agents.${cfg.agent};

      # Both sessions' shell commands run confined (Seatbelt on macOS): writes
      # only under the session's worktree, its bare git dir and caches, network
      # only to `allowedDomains`, and neither the secrets nor your home visible.
      # How is the agent's own business (`agent.session`). The `agent` user is
      # the outer boundary.
      denied = [
        "/run/agenix"
        "/var/run/agenix"
        "/var/run/agenix.d"
        "/private/var/run/agenix.d"
        "/Users/${config.system.primaryUser}"
      ];
      # Per-session worktree and its .bare git dir are granted by sessions.py
      # so a session on one repo cannot touch another repo's .bare/hooks.
      writable = [
        "${home}/.cache"
      ];
      # nix asks the daemon, which builds and fetches outside the sandbox.
      # Seatbelt matches the resolved path, and
      # /nix/var/nix/daemon-socket/socket links to the /var/run one.
      unixSockets = [
        "/nix/var/nix/daemon-socket/socket"
        "/private/var/run/nix-daemon.socket"
        # sccache's per-user server, which Rust dev shells point
        # RUSTC_WRAPPER at (SCCACHE_SERVER_UDS).
        "${home}/.cache/sccache/server.sock"
      ];
      session = agent.session {
        name = "github-agent";
        inherit
          home
          denied
          writable
          unixSockets
          ;
        inherit (cfg) allowedDomains;
      };

      configFile = pkgs.writeText "github-agent.json" (
        builtins.toJSON {
          inherit (cfg)
            appId
            label
            reposDir
            trustedBots
            timeoutMinutes
            concurrency
            ;
          inherit
            home
            path
            stateDir
            port
            ;
          # What sessions.py takes: the coordinator only reads, the
          # implementer writes.
          agent = removeAttrs session [ "phases" ] // {
            name = cfg.agent;
            exe = lib.getExe agent.package;
            credentialFile = if agent.secret == null then null else secrets.${agent.secret}.path;
            model = if cfg.model == null then agent.model else cfg.model;
            phases = {
              coordinator = session.phases.read;
              implementer = session.phases.write;
            };
          };
          needsInfoLabel = "${cfg.label}:needs-info";
          planApprovedLabel = "${cfg.label}:plan-approved";
          keyFile = secrets.github-agent.path;
          webhookSecretFile = secrets.github-webhook.path;
          caFile = ca;
          shell = lib.getExe pkgs.bashInteractive;
          git = lib.getExe pkgs.git;
          openssl = lib.getExe pkgs.openssl;
          coordinatorPrompt = builtins.readFile ./coordinator.md;
          implementerPrompt = builtins.readFile ./implementer.md;
        }
      );

      dispatcher = pkgs.writers.writePython3Bin "github-agent" {
        flakeIgnore = [ "E501" ];
        libraries = [ config.agentSessions ];
      } (builtins.readFile ./github_agent.py);

      # `github-agent-watch [owner/repo#n]`: follow an agent session live
      # (the latest one by default), or replay a finished one.
      watchFilter = pkgs.writeText "github-agent-watch.jq" ''
        fromjson? |
        def short: tostring | gsub("\n"; " ") | .[0:200];
        ${lib.concatMapStringsSep ",\n" (a: "(${a.transcript})") (lib.attrValues config.agents)}
      '';
      watch = pkgs.writeShellApplication {
        name = "github-agent-watch";
        runtimeInputs = with pkgs; [
          coreutils
          findutils
          jq
        ];
        text = ''
          dir=${lib.escapeShellArg stateDir}
          if [ $# -gt 0 ]; then
            if [[ "$1" == *#* ]]; then
              dir="$dir/''${1%%#*}/''${1##*#}"
            else
              dir="$dir/$1"
            fi
          fi
          file=$(find "$dir" -name '*.jsonl' -printf '%T@ %p\n' 2>/dev/null |
            sort -rn | head -n 1 | cut -d' ' -f2- || true)
          if [ -z "$file" ]; then
            echo "no transcript yet" >&2
            exit 1
          fi
          echo "following $file (q to quit)"
          # Job control puts the subshell in its own process group, so q can
          # stop tail and jq together (a bare pipeline sets PGID to tail, not $!).
          set -m
          ( tail -n +1 -F "$file" | jq -rR --unbuffered -f ${watchFilter} ) &
          pipeline=$!
          trap 'kill -- -$pipeline 2>/dev/null || true' EXIT INT TERM
          if [ -t 0 ]; then
            while IFS= read -rsn1 key; do
              [ "$key" = q ] && break
            done
          else
            wait "$pipeline"
          fi
        '';
      };

      # `valaxor <gh args>`: run gh as the App (valaxor[bot]) on the current
      # repo, or GH_REPO, with an installation token limited to issues and pull
      # requests on that repo alone (issues, labels, milestones, sub-issues; PR
      # comments, reviews, edits; no code or workflows, so it can't push or
      # merge). The App key is decrypted with the caller's own age identity
      # (they are a recipient of github-agent.age) and never touches disk.
      valaxor = pkgs.writeShellApplication {
        name = "valaxor";
        runtimeInputs = with pkgs; [
          age
          coreutils
          curl
          gh
          git
          jq
          openssl
        ];
        text = ''
          repo=''${GH_REPO:-}
          if [ -z "$repo" ]; then
            url=$(git remote get-url origin)
            repo=''${url#*github.com[:/]}
            repo=''${repo%.git}
          fi
          key=$(age -d -i "''${VALAXOR_IDENTITY:-$HOME/.ssh/id_ed25519}" ${secrets.github-agent.file})

          # The same JWT as the dispatcher's app_jwt().
          b64url() { openssl base64 -A | tr '+/' '-_' | tr -d '='; }
          now=$(date +%s)
          header=$(printf '%s' '{"alg":"RS256","typ":"JWT"}' | b64url)
          claims=$(jq -cn --argjson now "$now" --arg iss ${toString cfg.appId} \
            '{iat: ($now - 60), exp: ($now + 540), iss: $iss}' | tr -d '\n' | b64url)
          signing="$header.$claims"
          sig=$(printf '%s' "$signing" | openssl dgst -sha256 -sign <(printf '%s\n' "$key") | b64url)

          api() {
            curl -sS --fail-with-body -H "Authorization: Bearer $1" \
              -H "Accept: application/vnd.github+json" "''${@:2}"
          }
          id=$(api "$signing.$sig" "https://api.github.com/repos/$repo/installation" | jq -r .id)
          token=$(api "$signing.$sig" -X POST \
            -d "$(jq -cn --arg r "''${repo#*/}" '{repositories: [$r], permissions: {issues: "write", pull_requests: "write"}}')" \
            "https://api.github.com/app/installations/$id/access_tokens" | jq -r .token)

          export GH_TOKEN=$token GH_REPO=$repo
          exec gh "$@"
        '';
      };

      tailscale = lib.getExe config.services.tailscale.package;
    in
    {
      imports = [
        inputs.agenix.darwinModules.default
        # Every agent `githubAgent.agent` can name.
        self.modules.darwin.claude
        self.modules.darwin.codex
        self.modules.darwin.antigravity-cli
        self.modules.darwin.allowed-unfree
        self.modules.darwin.daemon-users
        self.modules.darwin.tailscale
      ];

      options.githubAgent = {
        appId = lib.mkOption {
          type = lib.types.ints.positive;
          description = ''
            ID of the GitHub App the agent acts as (on the app's settings page).
            Permissions and webhook events are in README.md.
          '';
        };

        label = lib.mkOption {
          type = lib.types.str;
          default = "agent";
          description = ''
            Issues and PRs with this label are worked on. The agent adds
            `<label>:needs-info` while it waits for an answer, and implements
            an issue's plan only once the issue has `<label>:plan-approved`
            (follow-ups on its PR and labelled PRs don't wait for it).
          '';
        };

        reposDir = lib.mkOption {
          type = lib.types.str;
          default = "${home}/repos";
          description = "Where the agent keeps its clones, as <owner>/<repo>/{.bare,main,issue-<n>,pr-<n>}.";
        };

        trustedBots = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          # CI files failures as issues and comments on them.
          default = [ "github-actions[bot]" ];
          description = ''
            Accounts whose comments count besides people with write access to
            the repo (owners, members, collaborators). Anyone else's comments
            are never shown to the agent.
          '';
        };

        agent = lib.mkOption {
          type = lib.types.enum (lib.attrNames config.agents);
          default = meta.agent;
          description = "Coding agent both sessions run (the agents module defines them). Its credentials have to be in place first, see README.md.";
        };

        model = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
          description = "Model the sessions run on; null is the agent's default.";
        };

        timeoutMinutes = lib.mkOption {
          type = lib.types.ints.positive;
          default = 60;
          description = "Per session (coordinator, implementer).";
        };

        concurrency = lib.mkOption {
          type = lib.types.ints.positive;
          # Each run is an agent session plus Nix evaluations; the host decides
          # how many fit next to whatever else it runs.
          default = 1;
          description = "Issues and PRs worked on at once.";
        };

        packages = lib.mkOption {
          type = lib.types.listOf lib.types.package;
          default = [ ];
          description = "Extra tools on the agents' PATH (most repos bring theirs through Nix).";
        };

        allowedDomains = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [
            "github.com"
            "*.github.com"
            "*.githubusercontent.com"
            "registry.npmjs.org"
            "registry.yarnpkg.com"
            "pypi.org"
            "files.pythonhosted.org"
            "crates.io"
            "*.crates.io"
            "proxy.golang.org"
            "sum.golang.org"
            "cache.nixos.org"
            "*.cachix.org"
          ];
          description = "Where the agents' shell commands may connect (package registries, mostly).";
        };
      };

      config = {
        allowedUnfree = agent.unfree;

        daemonUsers.${user} = {
          uid = 483;
          inherit home;
          dirs = [
            home
            cfg.reposDir
            stateDir
            "${home}/.cache"
          ];
          logs = [
            "/var/log/github-agent.log"
            "/var/log/github-agent.err"
          ];
        };

        age.secrets =
          lib.genAttrs
            (
              [
                "github-agent"
                "github-webhook"
              ]
              ++ lib.optional (agent.secret != null) agent.secret
            )
            (name: {
              file = ../../../secrets/${name}.age;
              owner = user;
              mode = "0400";
            });

        environment.systemPackages = [
          watch
          valaxor
        ];

        launchd.daemons.github-agent.serviceConfig = {
          Label = "com.github-agent";
          UserName = user;
          GroupName = user;
          # See the wait4path rationale on the prometheus daemon.
          ProgramArguments = [
            "/bin/sh"
            "-c"
            ''
              /bin/wait4path "$0"
              exec "$0" "$@"
            ''
            (lib.getExe dispatcher)
            "${configFile}"
          ];
          EnvironmentVariables = {
            HOME = home;
            SSL_CERT_FILE = ca;
          };
          WorkingDirectory = home;
          RunAtLoad = true;
          KeepAlive = true;
          ThrottleInterval = 60;
          StandardOutPath = "/var/log/github-agent.log";
          StandardErrorPath = "/var/log/github-agent.err";
        };

        # GitHub can't reach the tailnet, so Funnel exposes the one path
        # publicly over HTTPS and proxies it to the dispatcher. The tailnet
        # policy must grant `funnel` to this node, with HTTPS certificates on.
        # tailscaled keeps the setting; this reapplies it at boot, once
        # tailscaled is logged in.
        launchd.daemons.github-agent-funnel.serviceConfig = {
          Label = "com.github-agent.funnel";
          ProgramArguments = [
            "/bin/sh"
            "-c"
            ''
              /bin/wait4path "$0"
              for _ in $(seq 60); do
                if "$0" status --peers=false >/dev/null 2>&1; then
                  exec "$0" funnel --bg --yes --https=${toString funnelPort} \
                    --set-path=${funnelPath} http://127.0.0.1:${toString port}
                fi
                sleep 5
              done
              exit 1
            ''
            tailscale
          ];
          RunAtLoad = true;
          KeepAlive.SuccessfulExit = false;
          ThrottleInterval = 60;
          StandardOutPath = "/var/log/github-agent-funnel.log";
          StandardErrorPath = "/var/log/github-agent-funnel.log";
        };
      };
    };
}
