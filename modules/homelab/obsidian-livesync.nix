# CouchDB as the server for Obsidian's Self-hosted LiveSync plugin, at
# https://obsidian.<domain> (Obsidian on iOS only syncs over HTTPS with a
# trusted certificate).
{ self, ... }:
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
        # What the LiveSync docs ask for: auth on every request, room for
        # large attachments, and CORS for the desktop and mobile app origins.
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
          # Built-in metrics on a separate, unauthenticated port.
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
        if [ -f ${couchdb.configFile} ]; then
          ${lib.getExe pkgs.gawk} '/^\[/ { skip = ($0 == "[admins]") } !skip' ${couchdb.configFile} > ${couchdb.configFile}.tmp
          mv ${couchdb.configFile}.tmp ${couchdb.configFile}
        fi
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
}
