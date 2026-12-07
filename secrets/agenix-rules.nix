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
  "pihole-webpassword.age".publicKeys = [
    keys.afresquet
    keys.homeServer
    keys.homeServerHost
  ];
  "qbittorrent-webuipw.age".publicKeys = [
    keys.afresquet
    keys.homeServer
    keys.homeServerHost
  ];
  "mullvad-wg.age".publicKeys = [
    keys.afresquet
    keys.homeServer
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
  # Desktop MAC address for wake-desktop: raw single-line file.
  "desktop-mac.age".publicKeys = [
    keys.afresquet
    keys.homeServer
    keys.homeServerHost
  ];
  "explo-env.age".publicKeys = [
    keys.afresquet
    keys.homeServer
    keys.homeServerHost
  ];
  # Attic's JWT signing key: ATTIC_SERVER_TOKEN_RS256_SECRET_BASE64= line.
  "attic-server.age".publicKeys = [
    keys.afresquet
    keys.homeServer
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
