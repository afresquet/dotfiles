{ self, ... }:
{
  # Apart from the aspect because Caddy serves the Pi's domain with its
  # Cloudflare certificate, which other hosts have neither the names nor the
  # token for.
  flake.modules.nixos.home-assistant-proxy = {
    imports = with self.modules.nixos; [
      home-assistant
      caddy
      dashboard
    ];

    reverseProxy.services.home-assistant.upstream = "127.0.0.1:8123";

    dashboard.services.home-assistant = {
      group = "System";
      name = "Home Assistant";
      icon = "home-assistant.png";
      description = "Home automation";
      widget = {
        type = "homeassistant";
        url = "http://127.0.0.1:8123";
        key = "{{HOMEPAGE_VAR_HOMEASSISTANT_TOKEN}}";
      };
    };
  };

  flake.modules.nixos.home-assistant =
    {
      lib,
      config,
      pkgs,
      ...
    }:
    let
      cfg = config.home-assistant-container;
      dataDir = "/var/lib/home-assistant";
      # Kept current by `nix run .#update-pins`.
      hacs = lib.importJSON ./hacs.json;
      hacsSrc = pkgs.runCommand "hacs-${hacs.version}" { nativeBuildInputs = [ pkgs.unzip ]; } ''
        unzip -q ${
          pkgs.fetchurl {
            url = "https://github.com/hacs/integration/releases/download/${hacs.version}/hacs.zip";
            inherit (hacs) hash;
          }
        } -d $out
      '';

      # Body of HA's `prometheus:` integration. Drops as the include target so
      # we own the metric filter declaratively without touching configuration.yaml.
      prometheusYaml = builtins.toFile "ha-prometheus.yaml" ''
        # Managed by the dotfiles flake (the home-assistant aspect). Edit it there.
        filter:
          include_domains:
            - sensor
            - binary_sensor
            - light
            - switch
            - climate
            - person
            - sun
            - weather
      '';

      # HA packages (https://www.home-assistant.io/docs/configuration/packages/),
      # one YAML file each, loaded from ${dataDir}/packages. The directory is fully
      # Nix-owned: it's wiped and repopulated on every start.
      packagesDir = pkgs.linkFarm "ha-packages" (
        lib.mapAttrsToList (name: path: {
          name = "${name}.yaml";
          inherit path;
        }) cfg.packages
      );

      # Minimal hand-written HA dashboard. No good Prometheus-based HA dashboard
      # exists on grafana.com (most are InfluxDB). Stored as a static JSON file
      # so UI edits round-trip via `export-grafana-dashboard`.
      haDashboardJson = ./monitoring/dashboards/home-assistant.json;
    in
    {
      imports = [
        self.modules.nixos.podman
        self.modules.nixos.monitoring-options
      ];

      options.home-assistant-container = {
        packages = lib.mkOption {
          type = lib.types.attrsOf lib.types.path;
          default = { };
          example = lib.literalExpression "{ dune_weaver = ./home-assistant/dune-weaver.yaml; }";
          description = ''
            Home Assistant packages, as name → YAML file. Installed into
            ${dataDir}/packages and loaded via `homeassistant: packages:`.
            Entities and automations defined here are read-only in the UI.
          '';
        };

        hacs.enable = lib.mkEnableOption "HACS (Home Assistant Community Store)";

        trustedProxies = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [ ];
          example = [ "100.64.0.0/10" ];
          description = ''
            Addresses or networks of reverse proxies in front of HA. HA answers
            400 to a forwarded request from any other proxy.
          '';
        };
      };

      config = {
        assertions = [
          {
            # HA skips a package whose name isn't a slug, logging only an error.
            assertion = lib.all (n: builtins.match "[a-z0-9_]+" n != null) (lib.attrNames cfg.packages);
            message = "home-assistant-container.packages names must match [a-z0-9_]+ (use underscores, not dashes).";
          }
        ];

        systemd.tmpfiles.rules = [
          "d ${dataDir} 0755 root root -"
        ];

        # HA's HomeKit Bridge integration assigns each bridge a TCP port starting
        # at 21063 and incrementing. mDNS (UDP 5353) is enough for iOS to discover
        # the bridge, but pairing/communication is TCP — without these open, iOS
        # sees the announce, gets a connection refused, and shows
        # "device not accessible". Range covers ~11 bridges, plenty.
        # Port 8123 is also open on the LAN so devices without Tailscale (e.g.
        # the TV's Vetro Home Assistant card) can reach HA's REST API (still
        # gated by a long-lived access token).
        networking.firewall = {
          allowedTCPPorts = [ 8123 ];
          allowedTCPPortRanges = [
            {
              from = 21063;
              to = 21073;
            }
          ];
        };
        virtualisation.oci-containers.containers.home-assistant = {
          image = "ghcr.io/home-assistant/home-assistant:stable";
          autoStart = true;
          volumes = [
            "${dataDir}:/config"
            "/etc/localtime:/etc/localtime:ro"
            "/run/dbus:/run/dbus:ro"
          ];
          environment.TZ = config.time.timeZone;
          extraOptions = [
            "--network=host"
            "--cap-add=NET_ADMIN"
            "--cap-add=NET_RAW"
            # Place the container payload inside the podman-home-assistant.service
            # cgroup so cAdvisor's per-unit metrics reflect actual usage.
            "--cgroups=split"
          ];
        };

        # Sync HACS into the persistent config dir before the container starts.
        # Bind-mounting from /nix/store would require exposing the store inside
        # the container; copying keeps the container self-contained and lets HA
        # treat it as a normal custom_component.
        systemd.services.home-assistant-hacs-install = lib.mkIf cfg.hacs.enable {
          description = "Install HACS into Home Assistant config dir";
          requiredBy = [ "podman-home-assistant.service" ];
          before = [ "podman-home-assistant.service" ];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            ExecStart = lib.getExe (
              pkgs.writeShellApplication {
                name = "home-assistant-hacs-install";
                runtimeInputs = [ pkgs.coreutils ];
                text = ''
                  install -d -m 0755 ${dataDir}/custom_components
                  rm -rf ${dataDir}/custom_components/hacs
                  cp -r ${hacsSrc} ${dataDir}/custom_components/hacs
                  chmod -R u+w ${dataDir}/custom_components/hacs
                '';
              }
            );
          };
        };

        systemd.services.home-assistant-packages = lib.mkIf (cfg.packages != { }) {
          description = "Install Nix-managed Home Assistant packages";
          requiredBy = [ "podman-home-assistant.service" ];
          before = [ "podman-home-assistant.service" ];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            ExecStart = lib.getExe (
              pkgs.writeShellApplication {
                name = "home-assistant-packages";
                runtimeInputs = [
                  pkgs.coreutils
                  pkgs.gnugrep
                ];
                text = ''
                  rm -rf ${dataDir}/packages
                  install -d -m 0755 ${dataDir}/packages
                  cp -L ${packagesDir}/*.yaml ${dataDir}/packages/
                  chmod 0644 ${dataDir}/packages/*.yaml

                  config=${dataDir}/configuration.yaml
                  # Same idempotent-append approach as the prometheus include below,
                  # seeding default_config on a fresh install. Bail out loudly if a
                  # `homeassistant:` block was added by hand, rather than writing a
                  # duplicate key HA would refuse to parse.
                  [ -f "$config" ] || printf 'default_config:\n' > "$config"
                  if ! grep -Eq '^homeassistant:' "$config"; then
                    printf '\n# Managed by the dotfiles flake (the home-assistant aspect).\nhomeassistant:\n  packages: !include_dir_named packages\n' \
                      >> "$config"
                  elif ! grep -Eq '^\s+packages: !include_dir_named packages' "$config"; then
                    echo "configuration.yaml has a homeassistant: block without the packages include" >&2
                    exit 1
                  fi
                '';
              }
            );
          };
        };

        # ─── Monitoring ───
        # HA's built-in /api/prometheus endpoint serves metrics for every entity.
        # Requires a long-lived access token (LLAT) on the scraper + a `prometheus:`
        # block in HA's config. We own the integration's body declaratively via
        # an `!include`d sub-file; configuration.yaml gets the include directive
        # idempotently appended on first run.
        systemd.services.home-assistant-prometheus-config = {
          description = "Install Prometheus integration config for HA";
          requiredBy = [ "podman-home-assistant.service" ];
          before = [ "podman-home-assistant.service" ];
          # Both edit configuration.yaml.
          after = [ "home-assistant-packages.service" ];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            ExecStart = lib.getExe (
              pkgs.writeShellApplication {
                name = "home-assistant-prometheus-config";
                runtimeInputs = [
                  pkgs.coreutils
                  pkgs.gnugrep
                ];
                text = ''
                  install -m 0644 ${prometheusYaml} ${dataDir}/prometheus.yaml

                  config=${dataDir}/configuration.yaml

                  # Fresh install: HA hasn't booted yet, so configuration.yaml doesn't
                  # exist. Seed it with default_config (what HA itself writes on first
                  # run) plus our include, so the integration is wired from boot one.
                  if [ ! -f "$config" ]; then
                    printf 'default_config:\n\n# Managed by the dotfiles flake (the home-assistant aspect).\nprometheus: !include prometheus.yaml\n' \
                      > "$config"
                    exit 0
                  fi

                  # Existing install: only append if there's no `prometheus:` top-level
                  # key already (in any form). Matching on `^prometheus:` catches both
                  # `prometheus: !include …` and inline `prometheus:` blocks, avoiding
                  # the duplicate-key parse error HA would otherwise hit.
                  if ! grep -Eq '^prometheus:' "$config"; then
                    printf '\n# Managed by the dotfiles flake (the home-assistant aspect).\nprometheus: !include prometheus.yaml\n' \
                      >> "$config"
                  fi
                '';
              }
            );
          };
        };

        # HA keeps the http integration's settings in .storage/http and ignores
        # `http:` in YAML once it has migrated it (on its first start), so the
        # proxy settings are written there, while HA is stopped. A fresh
        # install has no file until HA's first start: restart it once after.
        systemd.services.home-assistant-http-config = lib.mkIf (cfg.trustedProxies != [ ]) {
          description = "Set HA's reverse-proxy settings";
          requiredBy = [ "podman-home-assistant.service" ];
          before = [ "podman-home-assistant.service" ];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            ExecStart = lib.getExe (
              pkgs.writeShellApplication {
                name = "home-assistant-http-config";
                runtimeInputs = [
                  pkgs.coreutils
                  pkgs.jq
                ];
                text = ''
                  storage=${dataDir}/.storage/http
                  if [ ! -f "$storage" ]; then
                    echo "$storage doesn't exist yet: restart HA once after its first start" >&2
                    exit 0
                  fi
                  jq --argjson proxies ${lib.escapeShellArg (builtins.toJSON cfg.trustedProxies)} \
                    '.data.stable += {use_x_forwarded_for: true, trusted_proxies: $proxies}' \
                    "$storage" > "$storage.new"
                  chmod 0600 "$storage.new"
                  mv "$storage.new" "$storage"
                '';
              }
            );
          };
        };

        # Container needs to restart when our integration config changes.
        systemd.services.podman-home-assistant.restartTriggers = [
          prometheusYaml
        ]
        ++ lib.optional (cfg.packages != { }) packagesDir
        ++ lib.optional cfg.hacs.enable hacsSrc
        ++ lib.optional (cfg.trustedProxies != [ ]) (builtins.toJSON cfg.trustedProxies);

        monitoring.exporters.home-assistant = {
          port = 8123;
          metricsPath = "/api/prometheus";
          bearerTokenFile = "/run/agenix/home-assistant-llat";
        };
        monitoring.dashboards.home-assistant.json = haDashboardJson;
      };
    };
}
