{ self, config, ... }:
let
  inherit (config.meta) tailnet;
in
{
  flake.modules.nixos.jellyfin =
    { config, ... }:
    let
      # Fixed: Jellyfin takes its port from its own network.xml.
      port = 8096;
    in
    {
      imports = [
        self.modules.nixos.nixflix
        self.modules.nixos.proxy-options
        self.modules.nixos.dashboard-options
      ];

      age.secrets = {
        jellyfin-api-key.file = ../../secrets/jellyfin-api-key.age;
        jellyfin-admin-password.file = ../../secrets/jellyfin-admin-password.age;
      };

      nixflix.jellyfin = {
        enable = true;
        # The key nixflix's own setup services use, stored as "nixflix";
        # Homepage keeps its own.
        apiKey._secret = config.age.secrets.jellyfin-api-key.path;
        # Nixflix creates missing users but leaves existing credentials unchanged.
        users.Alvaro = {
          policy.isAdministrator = true;
          password._secret = config.age.secrets.jellyfin-admin-password.path;
        };
        # The Apple TV and phones use it straight over the LAN, not only
        # through Caddy. nixflix writes network.xml on every start, binding
        # to localhost unless told otherwise.
        openFirewall = true;
        network = {
          localNetworkAddresses = [ ];
          knownProxies = [ "127.0.0.1" ];
        };
        libraries.Books = {
          collectionType = "books";
          paths = [ "${config.nixflix.mediaDir}/books" ];
        };
      };

      reverseProxy.services.jellyfin = {
        upstream = "127.0.0.1:${toString port}";
      };

      dashboard.services.jellyfin = {
        group = "Media";
        name = "Jellyfin";
        icon = "jellyfin.png";
        description = "Media server";
        widget = {
          type = "jellyfin";
          url = "http://127.0.0.1:${toString port}";
          key = "{{HOMEPAGE_VAR_JELLYFIN_API_KEY}}";

          enableBlocks = true;
          enableNowPlaying = true;
        };
      };
    };

  flake.modules.nixos.jellyfin-https =
    { config, lib, ... }:
    let
      inherit (config.reverseProxy.services.jellyfin) host upstream;
      magicHost = "${lib.toLower config.networking.hostName}.${tailnet}";
      proxy = "reverse_proxy ${upstream}";
    in
    {
      imports = with self.modules.nixos; [
        jellyfin
        cloudflare-acme
        tailscale-client
      ];

      # A machine share grants access by port. Keep the Pi-only backends off 443.
      networking.firewall.interfaces.tailscale0.allowedTCPPorts = [ 443 ];
      security.acme.certs.${host}.domain = host;
      services = {
        tailscale.permitCertUid = config.services.caddy.user;
        caddy = {
          enable = true;
          virtualHosts = {
            ${host} = {
              useACMEHost = host;
              extraConfig = proxy;
            };
            ${magicHost}.extraConfig = ''
              tls {
                get_certificate tailscale
              }
              ${proxy}
            '';
          };
        };
      };
    };

  flake.modules.nixos.jellyfin-aurora = { pkgs, ... }: {
    imports = [ self.modules.nixos.jellyfin ];

    # Aurora's VA-API driver opens the V4L2 devices as well as the DRM render node.
    systemd.services.jellyfin.serviceConfig.SupplementaryGroups = [
      "video"
      "render"
    ];

    nixflix.jellyfin = {
      # Aurora's VA-API decoder works, but scale_vaapi fails with EndPicture without
      # BeginPicture. Omitting that filter selects Jellyfin's CPU copy-back path.
      package =
        if pkgs.jellyfin.version != "12.4" then
          throw "Retest VA-API scaling and encoding on the M4 before updating the Jellyfin copy-back workaround."
        else
          pkgs.jellyfin.overrideAttrs (old: {
            postPatch = (old.postPatch or "") + ''
              substituteInPlace MediaBrowser.MediaEncoding/Encoder/EncoderValidator.cs \
                --replace-fail '"scale_vaapi",' '// Aurora requires VA-API copy-back for software scaling.'
            '';
          });
      encoding = {
        hardwareAccelerationType = "vaapi";
        hardwareDecodingCodecs = [
          "h264"
          "hevc"
        ];
        enableDecodingColorDepth10Hevc = false;
        enableDecodingColorDepth10Vp9 = false;
        # VA-API encoding crashed FFmpeg while writing the Matroska header.
        enableHardwareEncoding = false;
      };
      system.trickplayOptions.enableHwAcceleration = true;
    };
  };
}
