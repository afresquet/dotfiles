let
  keys = import ./keys.nix;

  allHostKeys = with keys; [
    alvaroDesktopHost
    alvaroLaptopHost
    alvarosMacMiniHost
    homeServerHost
  ];
in
{
  "tailscale-auth.age".publicKeys = [ keys.afresquet ] ++ allHostKeys;
  # Dad-Server's own auth key, created with tag:dad so the node is tagged
  # (the tailnet policy keeps it away from the rest of the machines).
  "tailscale-auth-dad.age".publicKeys = [
    keys.afresquet
    keys.dadServerHost
  ];
  # HA long-lived access token: read on the Mac (where Prometheus runs).
  "home-assistant-llat.age".publicKeys = [
    keys.afresquet
    keys.alvarosMacMini
    keys.alvarosMacMiniHost
  ];
  # Grafana admin password: used by `export-grafana-dashboard` (Mac), where
  # Grafana itself runs. Raw single-line file, decrypted to
  # /run/agenix/grafana-password.
  "grafana-password.age".publicKeys = [
    keys.afresquet
    keys.alvarosMacMini
    keys.alvarosMacMiniHost
  ];
  "furbo-bridge.age".publicKeys = [
    keys.afresquet
    keys.homeServer
    keys.homeServerHost
  ];
  "pihole-webpassword.age".publicKeys = [
    keys.afresquet
    keys.homeServer
    keys.homeServerHost
  ];
  "qbittorrent-webuipw.age".publicKeys = [
    keys.afresquet
    keys.homeServer
    keys.alvarosMacMiniHost
    keys.homeServerHost
  ];
  "mullvad-wg.age".publicKeys = [
    keys.afresquet
    keys.homeServer
    keys.alvarosMacMiniHost
    keys.homeServerHost
  ];
  "homepage-api-keys.age".publicKeys = [
    keys.afresquet
    keys.homeServer
    keys.homeServerHost
  ];
  # Cloudflare API token for the Pi's wildcard certificate (DNS challenge):
  # CLOUDFLARE_DNS_API_TOKEN= line, Zone:DNS:Edit on afresquet.com.
  "cloudflare-dns.age".publicKeys = [
    keys.afresquet
    keys.homeServer
    keys.homeServerHost
  ];
  # CouchDB admin for Obsidian LiveSync: an INI fragment, `[admins]` then
  # `admin = <password>`.
  "couchdb-admin.age".publicKeys = [
    keys.afresquet
    keys.homeServer
    keys.homeServerHost
  ];
  # Desktop MAC address for Home Assistant's Wake desktop button.
  "desktop-mac.age".publicKeys = [
    keys.afresquet
    keys.homeServer
    keys.homeServerHost
  ];
  # Attic's JWT signing key: ATTIC_SERVER_TOKEN_RS256_SECRET_BASE64= line.
  "attic-server.age".publicKeys = [
    keys.afresquet
    keys.homeServer
    keys.alvarosMacMiniHost
    keys.homeServerHost
  ];
  # Telegram bot for agent alerts and the Telegram-connected Claude session,
  # one bot per machine. TELEGRAM_BOT_TOKEN= and TELEGRAM_CHAT_ID= lines.
  "agent-telegram-home-server.age".publicKeys = [
    keys.afresquet
    keys.homeServer
    keys.homeServerHost
  ];
  # The GitHub agent's App webhook secret: the raw value, one line.
  "github-webhook.age".publicKeys = [
    keys.afresquet
    keys.alvarosMacMini
    keys.alvarosMacMiniHost
  ];
  # Private key (PEM) of the GitHub App the agent acts as.
  "github-agent.age".publicKeys = [
    keys.afresquet
    keys.alvarosMacMini
    keys.alvarosMacMiniHost
  ];
  "agent-telegram-mac-mini.age".publicKeys = [
    keys.afresquet
    keys.alvarosMacMini
    keys.alvarosMacMiniHost
  ];
  # fuck-data-brokers on the Mac mini: FDB_SIMPLELOGIN_API_KEY=,
  # FDB_SMTP_USER= and FDB_SMTP_PASS= lines (Proton Mail Bridge's login).
  "data-brokers.age".publicKeys = [
    keys.afresquet
    keys.alvarosMacMiniHost
  ];
  # Long-lived Claude token for the GitHub agent's `agent` user (output of
  # `claude setup-token`), the raw value on one line.
  "claude-agent-token.age".publicKeys = [
    keys.afresquet
    keys.alvarosMacMini
    keys.alvarosMacMiniHost
  ];
  # The same for `meta.agent = "codex"`: a Codex auth.json (from
  # `codex login`, copied out of ~/.codex), which seeds the `agent` user's.
  "codex-agent-auth.age".publicKeys = [
    keys.afresquet
    keys.alvarosMacMini
    keys.alvarosMacMiniHost
  ];
}
# One raw value per file. Keep API keys in sync with the Homepage widgets.
// builtins.listToAttrs (
  map
    (name: {
      name = "${name}.age";
      value.publicKeys = [
        keys.afresquet
        keys.homeServer
        keys.alvarosMacMiniHost
        keys.homeServerHost
      ];
    })
    [
      "sonarr-api-key"
      "radarr-api-key"
      "prowlarr-api-key"
      # Shared web login for the *arr services.
      "arr-password"
      "rutracker-password"
      # The WebUI password in plain text, which the *arr apps log in with;
      # qbittorrent-webuipw holds its PBKDF2 hash for qBittorrent itself.
      "qbittorrent-password"
      "jellyfin-api-key"
      # Jellyfin credentials used by nixflix and Seerr.
      "jellyfin-admin-password"
      "seerr-api-key"
      # slskd web credentials and API key.
      "slskd-password"
      "slskd-api-key"
      "soulseek-password"
      "navidrome-password"
      # Aurral requires a key of at least 32 characters alongside the admin login.
      "aurral-api-key"
      "aurral-password"
      # Bazarr's API key and its subtitle provider accounts.
      "bazarr-api-key"
      "bazarr-opensubtitles-password"
      "bazarr-subdl-api-key"
    ]
)
