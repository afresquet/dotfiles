{ self, inputs, ... }:
{
  flake.modules.nixos.arr =
    {
      lib,
      config,
      options,
      modulesPath,
      ...
    }:
    let
      # All on the host (nixflix keeps the *arrs out of the VPN), on loopback.
      apps = {
        radarr = 7878;
        sonarr = 8989;
        lidarr = 8686;
        prowlarr = 9696;
        bazarr = 6767;
        jellyseerr = 5055;
      };
      secret = name: { _secret = config.age.secrets.${name}.path; };

      # The login of every *arr's web UI.
      arrConfig = name: {
        apiKey = secret "${name}-api-key";
        hostConfig = {
          username = "afresquet";
          password = secret "arr-password";
        };
      };

      exporterPorts = {
        radarr = 9707;
        sonarr = 9708;
        lidarr = 9709;
        prowlarr = 9711;
        bazarr = 9712;
      };
    in
    {
      # Unstable's module, for its declarative settings.
      disabledModules = [ "services/misc/bazarr.nix" ];
      imports = [
        "${inputs.nixpkgs}/nixos/modules/services/misc/bazarr.nix"
        self.modules.nixos.nixflix
        self.modules.nixos.qbittorrent
        self.modules.nixos.jellyfin
        self.modules.nixos.caddy
        self.modules.nixos.dashboard
        self.modules.nixos.monitoring-options
      ];

      assertions = [
        {
          assertion = !lib.hasInfix "DYNACONF" (builtins.readFile "${modulesPath}/services/misc/bazarr.nix");
          message = "arr: the Pi's nixpkgs (${lib.trivial.release}) now has a Bazarr module with declarative settings; drop the unstable module import in modules/homelab/arr.nix";
        }
      ];

      age.secrets =
        lib.genAttrs
          [
            "sonarr-api-key"
            "radarr-api-key"
            "lidarr-api-key"
            "prowlarr-api-key"
            "arr-password"
            "rutracker-password"
            "seerr-api-key"
            "bazarr-api-key"
            "bazarr-opensubtitles-password"
            "bazarr-subdl-api-key"
          ]
          (name: {
            file = ../../secrets/${name}.age;
          });

      nixflix = {
        sonarr = {
          enable = true;
          config = arrConfig "sonarr";
        };
        radarr = {
          enable = true;
          config = arrConfig "radarr";
        };
        lidarr = {
          enable = true;
          config = arrConfig "lidarr";
        };
        prowlarr = {
          enable = true;
          config = arrConfig "prowlarr" // {
            indexers = [
              {
                name = "Nyaa.si";
                prefer_magnet_links = true;
                sort = 0;
                type = 1;
              }
              {
                name = "RuTracker.org";
                username = "das313";
                password = secret "rutracker-password";
              }
              { name = "The Pirate Bay"; }
              { name = "YTS"; }
            ];
          };
        };

        seerr = {
          enable = true;
          apiKey = secret "seerr-api-key";
          # Request in 1080p by default (the apps' built-in profile). Setting an
          # instance replaces the one nixflix generates, so build on its default.
          radarr = lib.mapAttrs (
            _: i: i // { activeProfileName = "HD-1080p"; }
          ) options.nixflix.seerr.radarr.default;
          sonarr = lib.mapAttrs (
            _: i: i // { activeProfileName = "HD-1080p"; }
          ) options.nixflix.seerr.sonarr.default;
        };
      };

      # Bazarr has no nixflix module. Its settings override config.yaml at
      # every start; language profiles live in its database, so they and the
      # default profile for new series and movies stay in the UI.
      services.bazarr = {
        enable = true;
        settings = {
          auth.apikey = secret "bazarr-api-key";
          general = {
            use_sonarr = true;
            use_radarr = true;
            use_jellyfin = true;
            enabled_providers = [
              "embeddedsubtitles"
              "gestdown"
              "opensubtitlescom"
              "subdl"
              "subtis"
              "supersubtitles"
              "tvsubtitles"
              "yifysubtitles"
            ];
          };
          sonarr = {
            ip = "127.0.0.1";
            port = apps.sonarr;
            apikey = secret "sonarr-api-key";
          };
          radarr = {
            ip = "127.0.0.1";
            port = apps.radarr;
            apikey = secret "radarr-api-key";
          };
          # Asks Jellyfin to rescan an item once its subtitles change, with
          # the key nixflix's own services use.
          jellyfin = {
            url = "http://127.0.0.1:${toString config.nixflix.jellyfin.network.internalHttpPort}";
            apikey = secret "jellyfin-api-key";
            update_movie_library = true;
            update_series_library = true;
          };
          opensubtitlescom = {
            username = "afresquet";
            password = secret "bazarr-opensubtitles-password";
          };
          subdl.api_key = secret "bazarr-subdl-api-key";
        };
      };
      users.users.bazarr.extraGroups = [ "media" ];
      systemd.services.bazarr = {
        unitConfig.RequiresMountsFor = [ "/mnt/hdd" ];
        # The library is shared through the media group: the module's
        # default umask left the subtitles Bazarr writes 0644.
        serviceConfig.UMask = "0002";
      };

      reverseProxy.services = lib.mapAttrs (_name: port: {
        upstream = "127.0.0.1:${toString port}";
      }) apps;

      dashboard.services =
        let
          appMeta = {
            radarr = {
              displayName = "Radarr";
              description = "Movies";
            };
            sonarr = {
              displayName = "Sonarr";
              description = "TV shows";
            };
            lidarr = {
              displayName = "Lidarr";
              description = "Music";
            };
            bazarr = {
              displayName = "Bazarr";
              description = "Subtitles";
            };
            prowlarr = {
              displayName = "Prowlarr";
              description = "Indexer manager";
            };
            jellyseerr = {
              displayName = "Jellyseerr";
              description = "Media requests";
            };
          };
        in
        lib.mapAttrs (
          name: port:
          let
            meta = appMeta.${name};
          in
          {
            group = "Media";
            name = meta.displayName;
            icon = "${name}.png";
            inherit (meta) description;
            widget = {
              type = name;
              url = "http://127.0.0.1:${toString port}";
              key = "{{HOMEPAGE_VAR_${lib.toUpper name}_API_KEY}}";
            };
          }
        ) apps;

      # ─── Monitoring (exportarr) ───
      # The exporters read the same API keys nixflix and Bazarr's settings set.
      services.prometheus.exporters = lib.mapAttrs' (
        name: port:
        lib.nameValuePair "exportarr-${name}" {
          enable = true;
          listenAddress = "0.0.0.0";
          inherit port;
          url = "http://127.0.0.1:${toString apps.${name}}";
          apiKeyFile = config.age.secrets."${name}-api-key".path;
        }
      ) exporterPorts;

      monitoring.exporters = lib.mapAttrs' (
        name: port: lib.nameValuePair "exportarr-${name}" { inherit port; }
      ) exporterPorts;

      # onedr0p/exportarr's bundled "all-in-one" dashboard for Prowlarr +
      # Radarr/Sonarr/Lidarr (Readarr and Sabnzbd panels stay empty: we don't
      # run them), from the source of the exporter we run.
      monitoring.dashboards.exportarr.json = "${config.services.prometheus.exporters.exportarr-radarr.package.src}/examples/grafana/dashboard2.json";
    };
}
