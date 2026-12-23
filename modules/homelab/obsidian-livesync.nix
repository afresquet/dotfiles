{ inputs, self, ... }:
{
  flake.modules.nixos.obsidian-livesync =
    {
      lib,
      config,
      pkgs,
      ...
    }:
    let
      inherit (config.services) couchdb;
      metricsPort = 17986;
    in
    {
      imports = [
        inputs.agenix.nixosModules.default
        self.modules.nixos.caddy
        self.modules.nixos.dashboard
        self.modules.nixos.monitoring-options
      ];

      # `[admins]` section with `admin = <password>`. Kept out of the store.
      age.secrets.couchdb-admin = {
        file = ../../secrets/couchdb-admin.age;
        owner = couchdb.user;
      };

      services.couchdb = {
        enable = true;
        extraConfigFiles = [ config.age.secrets.couchdb-admin.path ];
        extraConfig = {
          couchdb = {
            single_node = true;
            max_document_size = 50000000;
          };
          # One copy of each database: the default of 3 is for a cluster, and
          # on a single node it only logs an error on every database creation.
          cluster.n = 1;
          chttpd = {
            # Like `require_valid_user`, but leaves /_up open for the
            # blackbox probe.
            require_valid_user_except_for_up = true;
            max_http_request_size = 4294967296;
            enable_cors = true;
          };
          chttpd_auth.authentication_redirect = "/_utils/session.html";
          httpd."WWW-Authenticate" = ''Basic realm="couchdb"'';
          cors = {
            credentials = true;
            origins = "app://obsidian.md,capacitor://localhost,http://localhost";
          };
          prometheus = {
            additional_port = true;
            bind_address = "0.0.0.0";
            port = metricsPort;
          };
        };
      };

      # CouchDB hashes the plaintext admin password at startup and persists
      # the hash to its writable local.ini, where it would override the
      # secret after a password change. Admins come only from the secret.
      systemd.services.couchdb.preStart = lib.mkAfter ''
        (
          set -euo pipefail
          umask 077
          cfg=${lib.escapeShellArg couchdb.configFile}
          if [ -f "$cfg" ]; then
            tmp="$cfg.tmp"
            trap 'rm -f "$tmp"' EXIT
            ${lib.getExe pkgs.gawk} '/^\[/ { skip = ($0 == "[admins]") } !skip' "$cfg" > "$tmp"
            mv -f "$tmp" "$cfg"
          fi
        )
      '';

      reverseProxy.services.obsidian = {
        upstream = "127.0.0.1:${toString couchdb.port}";
        probePath = "/_up";
      };

      dashboard.services.obsidian = {
        group = "System";
        name = "Obsidian LiveSync";
        icon = "obsidian.png";
        description = "CouchDB for Obsidian sync";
        href = "https://${config.reverseProxy.services.obsidian.host}/_utils/";
      };

      monitoring.exporters.couchdb = {
        port = metricsPort;
        metricsPath = "/_node/_local/_prometheus";
      };
    };

  perSystem = { pkgs, ... }: {
    packages.livesync-cli = pkgs.buildNpmPackage {
      pname = "livesync-cli";
      version = "1.0.57";
      src = pkgs.fetchurl {
        url = "https://codeload.github.com/vrtmrz/obsidian-livesync/tar.gz/refs/tags/1.0.57";
        name = "livesync.tar.gz";
        hash = "sha256-+W0FOZ1pNsMk1oRu0mLjp10ocS82azN6/PFHOC7Myv4=";
      };
      npmDepsHash = "sha256-v8ubgF4AXPn/zIYnMoDzG2ZvYyYxiNHPGrBiutp0POg=";
      nodejs = pkgs.nodejs_24;
      npmBuildFlags = [ "--workspace=self-hosted-livesync-cli" ];
      nativeBuildInputs = [ pkgs.makeWrapper ];
      installPhase = ''
        mkdir -p "$out/lib" "$out/bin"
        npm prune --omit=dev --ignore-scripts --offline --workspace=self-hosted-livesync-cli
        unlink node_modules/self-hosted-livesync-cli
        for link in node_modules/webpeer node_modules/livesync-webapp; do
          if test -L "$link"; then unlink "$link"; fi
        done
        cp -R src/apps/cli/dist node_modules "$out/lib/"
        makeWrapper ${inputs.nixpkgs.lib.getExe pkgs.nodejs_24} "$out/bin/livesync-cli" --add-flags "$out/lib/dist/index.cjs"
      '';
    };
  };

  # Seed the private database and encrypted settings outside the Nix store
  # before activation. Never scan an absent vault as mass deletions.
  flake.modules.homeManager.obsidian-livesync =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      home = config.home.homeDirectory;
      state = "${home}/Library/Application Support/LiveSync";
      linuxState = "${config.xdg.dataHome}/livesync";
      cli = lib.getExe' self.packages.${pkgs.stdenv.hostPlatform.system}.livesync-cli "livesync-cli";
    in
    {
      systemd.user.services.livesync = lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
        Unit = {
          Description = "Synchronize the Obsidian vault";
          # A missing vault could otherwise propagate deletions to CouchDB.
          ConditionPathIsDirectory = [
            "${home}/Obsidian/Alvaro/.obsidian"
            "${linuxState}/db"
          ];
          ConditionFileNotEmpty = "${linuxState}/settings.json";
        };
        Service = {
          ExecStart = "${cli} ${linuxState}/db --vault ${home}/Obsidian/Alvaro --settings ${linuxState}/settings.json daemon";
          UMask = "0077";
          Restart = "always";
          RestartSec = 60;
        };
        Install.WantedBy = [ "default.target" ];
      };

      launchd.agents.livesync = lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
        enable = true;
        config = {
          ProgramArguments = [
            "/bin/sh"
            "-c"
            ''/bin/wait4path "$0" && test -d "$1" && test -d "$3/.obsidian" && test -s "$5" && exec "$0" "$@"''
            cli
            "${state}/db"
            "--vault"
            "${home}/Obsidian/Alvaro"
            "--settings"
            "${state}/settings.json"
            "daemon"
          ];
          KeepAlive = true;
          RunAtLoad = true;
          ThrottleInterval = 60;
          Umask = 63;
          StandardErrorPath = "${state}/daemon.log";
        };
      };
    };
}
