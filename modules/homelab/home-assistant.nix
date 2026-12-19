{ self, ... }:
{
  # Only the Pi has the DNS credentials for the shared domain.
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
      hacs = lib.importJSON ./hacs.json;
      hacsSrc = pkgs.runCommand "hacs-${hacs.version}" { nativeBuildInputs = [ pkgs.unzip ]; } ''
        unzip -q ${
          pkgs.fetchurl {
            url = "https://github.com/hacs/integration/releases/download/${hacs.version}/hacs.zip";
            inherit (hacs) hash;
          }
        } -d $out
      '';

      # Keep the metric filter declarative without replacing the user's configuration.yaml.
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

      # The packages directory is replaced on every start. Keep manual YAML elsewhere.
      packagesDir = pkgs.linkFarm "ha-packages" (
        lib.mapAttrsToList (name: path: {
          name = "${name}.yaml";
          inherit path;
        }) cfg.packages
      );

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

        # HomeKit discovery uses mDNS, but pairing needs a TCP port per bridge.
        # LAN devices without Tailscale also need direct access to the REST API.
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
            # Keep container usage visible in cAdvisor's per-unit metrics.
            "--cgroups=split"
          ];
        };

        # Copy HACS into the writable config directory to avoid mounting the Nix store.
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

        # After migration HA reads proxy settings from .storage/http. Edit it only
        # while HA is stopped. A new installation needs one restart to pick this up.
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
