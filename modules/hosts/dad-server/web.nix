{ self, config, ... }:
let
  inherit (config.meta) keys;
  docker = "docker.dad.afresquet.com";
  assistant = "home-assistant.dad.afresquet.com";
  tailnetAddress = "100.89.124.110";
in
{
  flake.modules.nixos.dad-web-dns = {
    imports = [ self.modules.nixos.pihole ];

    virtualisation.oci-containers.containers.pihole.environment.FTLCONF_misc_dnsmasq_lines =
      "host-record=${docker},${assistant},${tailnetAddress}";
  };

  flake.modules.nixos.dad-web =
    {
      lib,
      config,
      pkgs,
      ...
    }:
    let
      clients = [
        "192.168.68.0/22" # Dad's LAN
        "100.69.111.53" # Desktop
        "100.92.87.28" # Laptop
        "100.98.179.107" # iPhone
      ];
      cockpitAddress = "127.0.0.1:${toString config.services.cockpit.port}";
      proxy = upstream: {
        useACMEHost = docker;
        extraConfig = ''
          @outside not remote_ip ${lib.concatStringsSep " " clients}
          respond @outside 403
          reverse_proxy ${upstream}
        '';
      };
    in
    {
      imports = with self.modules.nixos; [
        cloudflare-acme
        home-assistant
      ];

      age.secrets.cloudflare-dns.file = ../../../secrets/cloudflare-dns-dad.age;
      security.acme.certs.${docker} = {
        domain = docker;
        extraDomainNames = [ assistant ];
        # A raw token in EnvironmentFile can be logged as an invalid assignment.
        environmentFile = null;
        credentialFiles.CLOUDFLARE_DNS_API_TOKEN_FILE = config.age.secrets.cloudflare-dns.path;
      };

      networking.firewall.interfaces = {
        enp3s0.allowedTCPPorts = [ 443 ];
        tailscale0.allowedTCPPorts = [ 443 ];
      };
      home-assistant-container.trustedProxies = [ "127.0.0.1" ];

      services = {
        caddy = {
          enable = true;
          # LAN port 80 already redirects to Home Assistant.
          globalConfig = "auto_https disable_redirects";
          virtualHosts = {
            ${docker} = proxy cockpitAddress;
            ${assistant} = proxy "127.0.0.1:8123";
          };
        };
        cockpit = {
          enable = true;
          showBanner = false;
          plugins = [ pkgs.cockpit-podman ];
          allowed-origins = [
            "https://${docker}"
            "wss://${docker}"
          ];
          settings.WebService = {
            ProtocolHeader = "X-Forwarded-Proto";
            LoginTo = false;
          };
        };
      };
      systemd.sockets.cockpit.listenStreams = lib.mkForce [
        ""
        cockpitAddress
      ];

      users.users.jorge = {
        isNormalUser = true;
        linger = true;
        openssh.authorizedKeys.keys = [ keys.jorgeMacBook ];
      };
    };
}
