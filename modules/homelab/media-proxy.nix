{ self, config, ... }:
let
  inherit (config.meta) macMiniAddress;
  port = 18081;
  piAddress = "100.85.40.30";
in
{
  flake.modules.nixos.media-backend = { lib, config, ... }: {
    imports = [ self.modules.nixos.proxy-options ];
    networking.firewall.interfaces.tailscale0.allowedTCPPorts = [ port ];
    services.caddy = {
      enable = true;
      globalConfig = ''
        servers {
          trusted_proxies static ${piAddress}
        }
      '';
      virtualHosts = lib.mapAttrs' (
        _: svc:
        lib.nameValuePair "http://${svc.host}:${toString port}" {
          logFormat = "";
          extraConfig = ''
            @pi remote_ip ${piAddress}
            handle @pi {
              reverse_proxy ${svc.upstream}
            }
            respond 403
          '';
        }
      ) config.reverseProxy.services;
    };
  };

  flake.modules.nixos.media-proxy =
    {
      lib,
      config,
      pkgs,
      ...
    }:
    let
      mini = self.nixosConfigurations.Alvaros-Mac-mini.config;
      # Keep existing SSH remotes, LAN clients and Music Assistant's loopback URL.
      forwards = {
        git-forward = mini.gitServer.port;
        navidrome-forward = mini.nixflix.navidrome.settings.Port;
        jellyfin-forward = mini.nixflix.jellyfin.network.internalHttpPort;
      };
    in
    {
      imports = [ self.modules.nixos.dashboard ];

      reverseProxy.services = lib.mapAttrs (
        _: svc:
        svc
        // {
          upstream = "${macMiniAddress}:${toString port}";
        }
      ) mini.reverseProxy.services;

      dashboard.services = lib.mapAttrs (
        name: svc:
        svc
        // {
          widget =
            if svc.widget == null then
              null
            else
              svc.widget
              // {
                url = "https://${config.reverseProxy.services.${name}.host}";
              };
        }
      ) mini.dashboard.services;

      networking.firewall = {
        interfaces.tailscale0.allowedTCPPorts = [ forwards.git-forward ];
        allowedTCPPorts = [
          forwards.navidrome-forward
          forwards.jellyfin-forward
        ];
      };
      systemd.sockets = lib.mapAttrs (_: p: {
        wantedBy = [ "sockets.target" ];
        socketConfig.ListenStream = toString p;
      }) forwards;
      systemd.services = lib.mapAttrs (_: p: {
        serviceConfig = {
          ExecStart = "${pkgs.systemd}/lib/systemd/systemd-socket-proxyd ${macMiniAddress}:${toString p}";
          DynamicUser = true;
        };
      }) forwards;
    };
}
