{ self, ... }:
{
  flake.modules.nixos.zigbee =
    { lib, config, ... }:
    let
      cfg = config.zigbee;
      # Z2M frontend, host-local (not 8080, which qbittorrent's wg portMapping uses).
      port = 8082;
      # Mosquitto, LAN + loopback (Z2M, HA, and LAN clients like the TV's Vetro bridge).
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
        # Anonymous on the trusted home LAN so local clients (Z2M, HA, and the
        # TV's Vetro MQTT bridge) connect without managing broker credentials.
        # `acl = [ "topic readwrite #" ]` is required: the NixOS module always
        # emits `acl_file` for the listener even with zero users, and an empty
        # ACL file is deny-everything in mosquitto. Without this line every
        # anonymous publish (including Z2M's HA discovery) is silently dropped.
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
            # MQTT discovery: Z2M publishes auto-config topics so paired devices
            # appear in HA automatically once HA's MQTT integration is added.
            # Nested key (not flat `homeassistant = true`) — the nixpkgs module
            # defines this option as an attrset (`homeassistant.enabled`) and the
            # two shapes can't be merged.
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
              # The default, 11, overlaps Wi-Fi channel 1, where the TP-Link
              # networks run; 25 sits above Wi-Fi channel 11. On a change, Z2M
              # broadcasts the new channel to the network it keeps; sleeping end
              # devices (the Aqara sensors) can miss it and need re-pairing.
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
