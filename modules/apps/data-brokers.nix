# Preserve the request history to avoid sending duplicate deletion requests.
{ self, ... }:
{
  flake.modules.nixos.data-brokers =
    {
      config,
      pkgs,
      lib,
      ...
    }:
    let
      user = "data-brokers";
      home = "/var/lib/${user}";
      history = "${home}/.fuck_data_brokers";
      package = self.packages.${pkgs.stdenv.hostPlatform.system}.fuck-data-brokers;
      bridge = config.services.protonmail-bridge.package;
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
          . "$CREDENTIALS_DIRECTORY/brokers"
          set +a
          fdb=${lib.getExe package}
          seen=${home}/.fuck_data_brokers/.telegram

          notify() {
            (
              set -a
              # shellcheck source=/dev/null
              . "$CREDENTIALS_DIRECTORY/telegram"
              curl -qfs --max-time 30 -o /dev/null \
                --config <(printf 'url = "https://api.telegram.org/bot%s/sendMessage"\ndata-urlencode = "chat_id=%s"\n' "$TELEGRAM_BOT_TOKEN" "$TELEGRAM_CHAT_ID") \
                --data-urlencode "text@-" < <(printf '%s' "$1" | head -c 4000)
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
            [ "$inbox" = "No new replies." ] || notify "Data broker replies:

          $inbox"
          else
            once inbox-error "Data brokers inbox failed:
          $inbox"
          fi
        '';
      };
      isolation = {
        User = user;
        Group = user;
        WorkingDirectory = home;
        UMask = "0077";
        PrivateTmp = true;
        ProtectHome = true;
        ProtectSystem = "strict";
        ReadWritePaths = [ home ];
        NoNewPrivileges = true;
        CapabilityBoundingSet = "";
      };
      # Bridge binds localhost. Reserve the configured IMAP and SMTP ports
      # for its own account, including during interactive setup.
      mailFirewall = pkgs.writeShellApplication {
        name = "data-brokers-firewall";
        runtimeInputs = [ pkgs.iptables ];
        text = ''
          rule=(-o lo -p tcp -m multiport --dports "1143,1025" -m owner ! --uid-owner data-brokers -j REJECT)
          for tool in iptables ip6tables; do
            if [[ "$1" == start ]]; then
              "$tool" -w -C OUTPUT "''${rule[@]}" 2>/dev/null || "$tool" -w -I OUTPUT 1 "''${rule[@]}"
            else
              "$tool" -w -D OUTPUT "''${rule[@]}" || true
            fi
          done
        '';
      };
    in
    {
      imports = [ self.modules.nixos.agent-telegram ];
      users.groups.${user} = { };
      users.users.${user} = {
        inherit home;
        group = user;
        isSystemUser = true;
        createHome = true;
        homeMode = "0700";
      };
      environment.systemPackages = [
        bridge
        pkgs.pass
        pkgs.gnupg
        package
      ];
      age.secrets = {
        data-brokers = {
          file = ../../secrets/data-brokers.age;
          owner = "root";
          mode = "0400";
        };
        # Never source a shell file owned by the interactive user.
        data-brokers-telegram = {
          file = config.agentTelegram.secretFile;
          owner = "root";
          mode = "0400";
        };
      };
      systemd.services = {
        data-brokers-firewall = {
          description = "Limit Bridge mail ports to the broker account";
          wantedBy = [ "multi-user.target" ];
          after = [ "firewall.service" ];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            ExecStart = "${lib.getExe mailFirewall} start";
            ExecStop = "${lib.getExe mailFirewall} stop";
          };
        };
        protonmail-bridge = {
          description = "Proton Mail Bridge for data brokers";
          wantedBy = [ "multi-user.target" ];
          requires = [ "data-brokers-firewall.service" ];
          wants = [ "network-online.target" ];
          after = [
            "data-brokers-firewall.service"
            "network-online.target"
          ];
          unitConfig.ConditionFileNotEmpty = "${home}/.password-store/.gpg-id";
          environment.HOME = home;
          path = [
            pkgs.pass
            pkgs.gnupg
          ];
          serviceConfig = isolation // {
            ExecStart = "${lib.getExe bridge} --noninteractive";
            Restart = "on-failure";
            RestartSec = 30;
          };
        };
        data-brokers = {
          description = "Process data broker replies and requests";
          after = [ "protonmail-bridge.service" ];
          requisite = [ "protonmail-bridge.service" ];
          unitConfig.ConditionFileNotEmpty = map (file: "${history}/${file}") [
            "state.json"
            "mail.json"
            "cert.pem"
          ];
          environment.HOME = home;
          serviceConfig = isolation // {
            Type = "oneshot";
            ExecStart = lib.getExe routine;
            LoadCredential = [
              "brokers:${config.age.secrets.data-brokers.path}"
              "telegram:${config.age.secrets.data-brokers-telegram.path}"
            ];
          };
        };
      };
      systemd.timers.data-brokers = {
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnActiveSec = "15min";
          OnUnitInactiveSec = "15min";
        };
      };
    };
}
