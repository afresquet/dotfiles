{ self, ... }:
{
  flake.modules.nixos.zigbee =
    { lib, config, ... }:
    let
      cfg = config.zigbee;
      port = 8082;
      mqttPort = 1883;
    in
    {
      imports = [
        self.modules.nixos.caddy
        self.modules.nixos.dashboard
      ];

      options.zigbee.device = lib.mkOption {
        type = lib.types.str;
        description = ''
          Stable path to the Zigbee coordinator. Use /dev/serial/by-id/usb-…
          rather than /dev/ttyUSB0 — kernel device numbers can renumber across
          reboots if any other USB serial device is present.
        '';
      };

      config = {
        # NixOS always emits an ACL file. An empty ACL denies anonymous MQTT
        # publishes, including Home Assistant discovery. Limit access to the trusted LAN.
        services.mosquitto = {
          enable = true;
          listeners = [
            {
              address = "0.0.0.0";
              port = mqttPort;
              omitPasswordAuth = true;
              settings.allow_anonymous = true;
              acl = [ "topic readwrite #" ];
            }
          ];
        };

        networking.firewall.allowedTCPPorts = [ mqttPort ];

        services.zigbee2mqtt = {
          enable = true;
          settings = {
            homeassistant.enabled = true;
            # Flip on temporarily via the frontend when pairing a new device.
            permit_join = false;

            mqtt.server = "mqtt://127.0.0.1:${toString mqttPort}";

            serial = {
              port = cfg.device;
              # The Sonoff Zigbee 3.0 USB Dongle Plus V1 (CC2652P); the V2
              # (EFR32MG21) is "ember".
              adapter = "zstack";
            };

            frontend = {
              host = "127.0.0.1";
              inherit port;
            };
            advanced = {
              # Channel 25 avoids local Wi-Fi interference. Sleeping devices can miss
              # a channel change and require pairing again.
              channel = 25;
              log_level = "info";
              # Without these, a sensor that dropped off the network keeps
              # showing its last LQI and state forever. last_seen adds a
              # timestamp; availability marks battery devices offline after 25h
              # of silence (HA entities go unavailable).
              last_seen = "ISO_8601";
            };
            availability.enabled = true;
          };
        };

        # Avoid the connect-retry loop on boot — start Z2M only once the broker
        # socket is up.
        systemd.services.zigbee2mqtt = {
          after = [ "mosquitto.service" ];
          wants = [ "mosquitto.service" ];
        };

        reverseProxy.services.zigbee2mqtt = {
          upstream = "127.0.0.1:${toString port}";
        };

        dashboard.services.zigbee2mqtt = {
          group = "System";
          name = "Zigbee2MQTT";
          icon = "zigbee2mqtt.png";
          description = "Zigbee gateway";
        };
      };
    };
}
