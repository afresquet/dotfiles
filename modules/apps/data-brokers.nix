# fuck-data-brokers: writes legal deletion requests to every registered data
# broker, sends them, reads the replies and chases the late ones. Letters go
# out through SimpleLogin, one random alias per broker, so no broker sees the
# Proton mailbox; mail itself goes through Proton Mail Bridge on localhost.
#
# Set up once by hand, on the machine (its records are not in this repo):
#   fuck-data-brokers setup                    name, jurisdiction, the Proton
#     mailbox marked reply-only, the old addresses brokers know as the others
#   fuck-data-brokers setup --mail bridge      Bridge's ports and its exported
#     TLS certificate (a PEM under ~)
#   fuck-data-brokers setup --simplelogin auto
#
# Its records (~/.fuck_data_brokers) are the only memory of what each broker
# was sent: lose them and every broker is written to again.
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

      # Everything that needs no decision: new letters, reminders once a legal
      # deadline passes and sending. A broker is never written to twice, so
      # running often only gets through the list sooner. Every 15 minutes
      # with 5 new letters a run, because SimpleLogin's API refuses (HTTP 429)
      # after about 5 new aliases and lets more through within the hour; what
      # it refuses stays queued for the next run.
      #
      # Replies are read with `inbox`, not `auto --inbox`: both mark what they
      # read as seen, but `auto` only counts it, so a reply it couldn't act on
      # (most of those SimpleLogin forwards) would never be shown again. What
      # `inbox` says goes to Telegram, as do new complaints to file and errors
      # (each once, and not the expected 429).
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
      # Its Telegram bot reports replies and problems.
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
