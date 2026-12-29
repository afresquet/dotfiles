# Dad-Server web access

Reserve the server's IPv4 address in the router. To find the current address,
run `ssh dad 'ip -4 addr show dev enp3s0'`. Create two **DNS only** A records
in Cloudflare's `afresquet.com` zone pointing to that private address.

| Record | HTTPS service |
| --- | --- |
| `docker.dad` | [Cockpit and Podman](https://docker.dad.afresquet.com) |
| `home-assistant.dad` | [Home Assistant](https://home-assistant.dad.afresquet.com) |

If the router filters public DNS responses containing private addresses,
use local DNS overrides for both names. No inbound port forwarding is needed.
Use HTTPS explicitly. LAN port 80 still goes to Home Assistant for
`http://home-assistant.local`.

## Remote access

On the tailnet, Pi-hole overrides only these two names with Dad-Server's
Tailscale IPv4 address. Caddy allows Dad's LAN and the desktop, laptop and
iPhone listed in `web.nix`. Check the addresses after re-enrolling a device
or changing the LAN subnet. Keep TCP 443 allowed in the tailnet policy for
those devices. Clients must use Pi-hole through Tailscale DNS.

Deploy Dad-Server first, then [deploy the Pi](../home-server/README.md)
to update DNS. Verify from a remote client with Tailscale connected.

```nu
curl -fsS -o /dev/null -w "%{remote_ip} %{http_code}\n" https://docker.dad.afresquet.com
curl -fsS -o /dev/null -w "%{remote_ip} %{http_code}\n" https://home-assistant.dad.afresquet.com
```

## First deployment

Dad-Server requires `secrets/cloudflare-dns-dad.age`. To rotate the dedicated
[Cloudflare token for Lego](https://go-acme.github.io/lego/dns/cloudflare/),
grant Zone Read and DNS Edit limited to `afresquet.com`. It can edit the whole
zone. Run `agenix -e cloudflare-dns-dad.age` in `secrets/` and enter only the
raw token on one line.

```nu
cd ~/dotfiles
nix run .#iets -- build .#checks
nix run .#deploy-dad
ssh -t dad 'sudo passwd jorge'
```

From the LAN, check that both URLs load with a trusted
certificate. Sign in to Cockpit as `jorge` and create containers under that
account. This is a regular Linux login with terminal access. Home Assistant
uses system Podman and its configuration directory is accessible only to root.
New container ports need matching LAN
firewall rules to be reachable from other devices.

## Doorbell

Jorge manages the rootless container named `go2rtc`. For new containers
that should start on boot, select **Restart policy → Always** in Cockpit.
For the existing container, run once in Cockpit's terminal as `jorge`:

```nu
podman update --restart=always go2rtc
systemctl --user enable podman-restart.service
```

Lingering lets Jorge's user services start without a login. After a reboot,
check `podman ps` and `journalctl --user -b -u podman-restart.service`.
If startup fails, check whether the LAN address was available when go2rtc
tried to bind its RTSP listener.

Jorge manages the HomeKit camera settings in Home Assistant. It shares the
host network and can reach go2rtc on loopback. Keep the API on port 1984
local and RTSP port 8554 closed to remote clients.
