{ self, ... }:
{
  flake.modules.nixos.arr =
    {
      lib,
      config,
      options,
      ...
    }:
    let
      apps = {
        radarr = 7878;
        sonarr = 8989;
        prowlarr = 9696;
        bazarr = 6767;
        jellyseerr = 5055;
      };
      secret = name: { _secret = config.age.secrets.${name}.path; };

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
        prowlarr = 9711;
        bazarr = 9712;
      };
    in
    {
      imports = [
        self.modules.nixos.nixflix
        self.modules.nixos.qbittorrent
        self.modules.nixos.jellyfin
        self.modules.nixos.proxy-options
        self.modules.nixos.dashboard-options
        self.modules.nixos.monitoring-options
      ];

      age.secrets =
        lib.genAttrs
          [
            "sonarr-api-key"
            "radarr-api-key"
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
          # An instance override replaces the entire generated profile. Extend the default.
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

      # Use the same API keys as the services so credential rotation reaches the exporters.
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

      monitoring.dashboards.exportarr.json = "${config.services.prometheus.exporters.exportarr-radarr.package.src}/examples/grafana/dashboard2.json";
    };
}
