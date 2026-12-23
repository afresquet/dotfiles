{ self, lib, ... }:
{
  perSystem =
    { pkgs, self', ... }:
    let
      test =
        name: inputs: script:
        pkgs.runCommand name
          {
            nativeBuildInputs = inputs;
          }
          ''
            export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.org
            export GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.org
            ${script}
            touch "$out"
          '';
      inherit (self.darwinConfigurations.Alvaros-Mac-mini.config) monitoring agents;
      telegramAgents = self.homeConfigurations."afresquet@Alvaros-Mac-mini".config.agents;
      alerts = lib.concatMap (
        host:
        lib.mapAttrsToList (name: a: {
          alert = lib.replaceStrings [ "-" ] [ "_" ] name;
          expr = "(${a.expr}) * 0 + 1";
          inherit (a) for;
        }) self.nixosConfigurations.${host}.config.monitoring.alerts
      ) ([ "Home-Server" ] ++ monitoring.hosts);
      json =
        name: value: pkgs.writeText name (builtins.unsafeDiscardStringContext (builtins.toJSON value));
    in
    {
      checks = {
        livesync-tests =
          let
            home = self.homeConfigurations."afresquet@Alvaros-Mac-mini".config;
            agent = home.launchd.agents.livesync.config;
            args = agent.ProgramArguments;
            guard = lib.replaceStrings [ "/bin/wait4path" ] [ "test -x" ] (builtins.elemAt args 2);
          in
          assert !(home.launchd.agents ? obsidian);
          assert agent.KeepAlive && agent.RunAtLoad && agent.Umask == 63;
          assert
            lib.drop 5 args == [
              "--vault"
              "${home.home.homeDirectory}/Obsidian/Alvaro"
              "--settings"
              "${home.home.homeDirectory}/Library/Application Support/LiveSync/settings.json"
              "daemon"
            ];
          test "livesync-tests" [ ] ''
            start() {
              sh -c ${lib.escapeShellArg guard} "${pkgs.coreutils}/bin/echo" db --vault "my vault" --settings settings daemon
            }
            mkdir db
            echo '{}' > settings
            if start; then exit 1; fi
            mkdir -p "my vault/.obsidian"
            start
            : > settings
            if start; then exit 1; fi
          '';
        furbo-tests =
          let
            pi = self.nixosConfigurations.Home-Server.config;
            unit = pi.systemd.user.services.furbo;
          in
          assert unit.unitConfig.ConditionUser == pi.system.primaryUser;
          assert pi.users.users.${pi.system.primaryUser}.linger;
          assert
            unit.unitConfig.ConditionPathExists == [
              "/run/agenix/furbo-bridge"
              "%h/.local/share/ha-furbo/data/furbo_session.json"
            ];
          test "furbo-tests" [ pkgs.python3 pkgs.bash pkgs.coreutils ] ''
            cd ${../homelab/furbo}
            PYTHONPATH=$PWD/bridge python -B ${../../tests/furbo.py}
          '';
        home-assistant-tests =
          let
            pi = self.nixosConfigurations.Home-Server.config;
            ha = pi.virtualisation.oci-containers.containers.home-assistant;
            inherit (pi.networking) firewall;
          in
          assert !(pi.systemd.timers ? home-assistant-sync);
          assert !(pi.systemd.services ? home-assistant-hacs-install);
          assert !(lib.any (lib.hasInfix "/dotfiles/") ha.volumes);
          assert lib.elem "--network=host" ha.extraOptions;
          assert lib.elem 1400 firewall.interfaces.end0.allowedTCPPorts;
          assert !(lib.elem 1400 firewall.allowedTCPPorts);
          assert !(lib.any (range: range.from <= 1400 && range.to >= 1400) firewall.allowedTCPPortRanges);
          assert pi.home-assistant-container.packages ? homekit;
          assert pi.home-assistant-container.packages ? electricity;
          assert pi.home-assistant-container.packages ? indoor_camera;
          assert lib.elem "/run/home-assistant/indoor-camera.json:/config/indoor-camera.json:ro" ha.volumes;
          assert lib.any (lib.hasSuffix ":/config/energy-costs.yaml:ro") ha.volumes;
          assert lib.any (lib.hasSuffix ":/config/custom_templates/energy.jinja:ro") ha.volumes;
          test "home-assistant-tests"
            [
              (pkgs.python3.withPackages (ps: [
                ps.pyyaml
                ps.jinja2
              ]))
            ]
            ''
              cd ${../hosts/home-server/home-assistant}
              python -B ${../../tests/home_assistant.py}
            '';
        github-agent-tests =
          test "github-agent-tests" [ pkgs.python3 pkgs.python3Packages.flake8 pkgs.git ]
            ''
              ln -s ${../ai/agents/sessions.py} agent_sessions.py
              export PYTHONPATH="$PWD:${../ai/github-agent}"
              flake8 -j1 --ignore E501 ${../ai/github-agent}/*.py agent_sessions.py
              export AGENT_REGISTRY=${
                json "providers.json" {
                  github = lib.attrNames agents;
                  telegram = lib.mapAttrs (_: a: a.telegram.channel) telegramAgents;
                }
              }
              python -B ${../../tests/github_agent_test.py}
            '';
        telegram-bridge-tests = test "telegram-bridge-tests" [ pkgs.python3 pkgs.python3Packages.flake8 ] ''
          ln -s ${../ai/agents/sessions.py} agent_sessions.py
          export PYTHONPATH="$PWD:${../ai/agents}"
          flake8 -j1 --ignore E501 ${../ai/agents/telegram_bridge.py}
          python -B ${../../tests/telegram_test.py}
        '';
        sandbox-tests = test "sandbox-tests" [ pkgs.gnutar ] ''
          bash ${../../tests/sandbox.sh} ${../dev/sandbox.sh}
        '';
        dotfiles-sync-tests = test "dotfiles-sync-tests" [ pkgs.git ] ''
          bash ${../../tests/sync.sh} ${../nix/dotfiles-sync.sh}
        '';
        backup-tests = test "backup-tests" [ pkgs.git pkgs.sqlite pkgs.rsync ] ''
          bash ${../../tests/backup.sh} ${../homelab/git-server-backup.sh}
        '';
        upgrade-pending-tests = test "upgrade-pending-tests" [ ] ''
          bash ${../../tests/upgrade.sh} ${lib.getExe self'.packages.upgrade-pending}
        '';
        taildrop-tests =
          let
            laptop = self.nixosConfigurations.Alvaro-Laptop.config;
            desktop = self.nixosConfigurations.Alvaro-Desktop.config;
            pi = self.nixosConfigurations.Home-Server.config;
            laptopHome = self.homeConfigurations."afresquet@Alvaro-Laptop".config;
            desktopHome = self.homeConfigurations."afresquet@Alvaro-Desktop".config;
            piHome = self.homeConfigurations."pi@Home-Server".config;
          in
          assert lib.elem "--operator=afresquet" laptop.services.tailscale.extraUpFlags;
          assert lib.elem "--operator=afresquet" laptop.services.tailscale.extraSetFlags;
          assert laptop.systemd.services.tailscaled-set.serviceConfig.RemainAfterExit;
          assert lib.elem "--operator=afresquet" desktop.services.tailscale.extraUpFlags;
          assert lib.elem "--operator=afresquet" desktop.services.tailscale.extraSetFlags;
          assert desktop.systemd.services.tailscaled-set.serviceConfig.RemainAfterExit;
          assert lib.elem "--operator=pi" pi.services.tailscale.extraUpFlags;
          assert lib.elem "--operator=pi" pi.services.tailscale.extraSetFlags;
          assert pi.systemd.services.tailscaled-set.serviceConfig.RemainAfterExit;
          assert laptopHome.taildrop.openLinks && laptopHome.taildrop.notify;
          assert
            laptopHome.systemd.user.services.taildrop-receive.Install.WantedBy
            == [ "graphical-session.target" ];
          assert desktopHome.taildrop.openLinks && desktopHome.taildrop.notify;
          assert
            desktopHome.systemd.user.services.taildrop-receive.Install.WantedBy
            == [ "graphical-session.target" ];
          assert !piHome.taildrop.openLinks && !piHome.taildrop.notify;
          assert piHome.systemd.user.services.taildrop-receive.Install.WantedBy == [ "default.target" ];
          test "taildrop-tests" [ ] ''
            bash ${../../tests/taildrop.sh} ${../system/taildrop-receive.sh}
          '';
        monitoring-tests = test "monitoring-tests" [ pkgs.prometheus.cli ] ''
          promtool check config --syntax-only ${json "prometheus.yml" monitoring.scrapeConfig}
          promtool check rules ${
            json "alerts.yml" {
              groups = [
                {
                  name = "homelab";
                  rules = alerts;
                }
              ];
            }
          }
        '';
      };
    };
}
