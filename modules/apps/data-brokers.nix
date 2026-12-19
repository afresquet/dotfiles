# Preserve ~/.fuck_data_brokers across migrations. Losing the records
# causes duplicate deletion requests. See README.md for initial setup.
{ inputs, self, ... }:
let
  secretPath = "/run/agenix/data-brokers";
in
{
  flake.modules.darwin.data-brokers =
    { config, ... }:
    {
      imports = [
        self.modules.darwin.agent-telegram
        self.modules.darwin.homebrew
        inputs.agenix.darwinModules.default
      ];

      # Bridge starts itself at login (its "Open on startup" setting, on by
      # default); the Mac mini logs in automatically.
      homebrew.casks = [ "protonmail-bridge" ];

      # FDB_SIMPLELOGIN_API_KEY=, FDB_SMTP_USER= and FDB_SMTP_PASS= lines (the
      # Bridge login, which IMAP reuses).
      age.secrets.data-brokers = {
        file = ../../secrets/data-brokers.age;
        owner = config.system.primaryUser;
        mode = "0400";
      };
    };

  flake.modules.homeManager.data-brokers =
    {
      lib,
      config,
      pkgs,
      ...
    }:
    let
      package = pkgs.fuck-data-brokers;

      # Limit batches to avoid SimpleLogin throttling. Read replies with inbox
      # because auto --inbox marks unhandled replies as seen without showing them.
      routine = pkgs.writeShellApplication {
        name = "data-brokers-routine";
        runtimeInputs = [
          pkgs.coreutils
          pkgs.curl
          pkgs.gnugrep
        ];
        text = ''
          set -a
          # shellcheck source=/dev/null
          . ${secretPath}
          set +a
          fdb=${lib.getExe package}
          seen=${config.home.homeDirectory}/.fuck_data_brokers/.telegram

          notify() {
            (
              set -a
              # shellcheck source=/dev/null
              . ${config.agentTelegram.envFile}
              curl -fsS --max-time 30 -o /dev/null \
                "https://api.telegram.org/bot$TELEGRAM_BOT_TOKEN/sendMessage" \
                --data-urlencode "chat_id=$TELEGRAM_CHAT_ID" \
                --data-urlencode "text=$(printf '%s' "$1" | head -c 4000)"
            ) || echo "data-brokers: Telegram message failed"
          }

          # Sends $2 under key $1 only when it differs from what was last sent.
          once() {
            mkdir -p "$seen"
            [ "$(cat "$seen/$1" 2>/dev/null)" = "$2" ] && return 0
            printf '%s' "$2" >"$seen/$1"
            if [ -n "$2" ]; then notify "$2"; fi
          }

          auto=$("$fdb" auto --limit 5 --send 2>&1) && failed= || failed=1
          echo "$auto"
          errors=$(grep -iE 'not refreshed|not read|nothing was sent|refused|error' <<<"$auto" | grep -v 'HTTP 429' || true)
          # SimpleLogin's rate limit stops the run with an error too; that one
          # is expected and its letters go out next time.
          if [ -n "$failed" ] && ! grep -q 'HTTP 429' <<<"$auto"; then errors=$auto; fi
          once errors "''${errors:+Data brokers run failed:
          $errors}"

          complaints=$(grep -oE 'Brokers to complain about: [0-9]+' <<<"$auto" | grep -oE '[0-9]+$' || echo 0)
          [ "$complaints" -gt "$(cat "$seen/complaints" 2>/dev/null || echo 0)" ] &&
            notify "Data brokers: $complaints to complain about. Run: fuck-data-brokers chase"
          mkdir -p "$seen"
          echo "$complaints" >"$seen/complaints"

          if inbox=$("$fdb" inbox 2>&1); then
            echo "$inbox"
            [ "$inbox" = "No new replies." ] || notify "Data broker replies:

          $inbox"
          else
            echo "$inbox"
            once inbox-error "Data brokers inbox failed:
          $inbox"
          fi
        '';
      };
      log = "${config.home.homeDirectory}/Library/Logs/data-brokers.log";
    in
    {
      imports = [ self.modules.homeManager.agent-telegram ];

      home.packages = [ package ];

      launchd.agents.data-brokers = lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
        enable = true;
        config = {
          ProgramArguments = [
            "/bin/sh"
            "-c"
            ''/bin/wait4path "$0" && exec "$0" "$@"''
            (lib.getExe routine)
          ];
          StartInterval = 900;
          StandardOutPath = log;
          StandardErrorPath = log;
        };
      };
    };
}
