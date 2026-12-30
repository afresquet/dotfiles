{ self, config, ... }:
let
  inherit (config.meta) macMiniAddress piAddress;
  port = 18081;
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
    { lib, config, ... }:
    let
      mini = self.nixosConfigurations.Alvaros-Mac-mini.config;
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
    };
}
