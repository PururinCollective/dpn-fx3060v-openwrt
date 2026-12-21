# Configuration

This page describes the `nijika` command, the options of
`/etc/config/nijika` and the stock configuration as UCI (`/etc/config/rtk`).

## The `nijika` command

```
nijika info [--json|--short|--live]   ONU state, RX/TX dBm, temperature, OLT vendor
nijika olt [--json]                   OLT provisioning: ME 131 / 256 / 84 / 171
nijika me <id|name> [--json]          any managed entity: olt ont ani uni vlan extvlan veip gem tcont ...
nijika ploam [password]               show/set PLOAM password
nijika sn [DLKIxxxxxxxx]              show/set GPON serial
nijika loid [id [password]]           show/set LOID
nijika ont [preset|factory]           ONT identity emulation (Huawei, Nokia, Skyworth, D-Link, NIJIKA)
nijika mode [hgu|sfu1|sfu2|compat|manage|factory]   OMCI_CUSTOM_* VLAN handling
nijika isp [unifi|maxis|time|...]     ISP VLAN/priority/MTU preset for the Internet WAN
nijika boot [status|0|1|try N]        firmware bank selection
nijika boot swap [now]                boot the other bank (now: swap and reboot)
nijika upgrade [--commit] <fw.bin>    write firmware to the other bank
nijika mib get|set|def|all|chain      stock configuration database
nijika boa [hidden|lan]               stock D-Link GUI on :8080: router-only or LAN
nijika doh [on|off|url|add|del <upstream>|mode <mode>]   Secure DNS status / switch / upstreams / upstream mode
nijika role [router|bridge|halfbridge]   Device role status / Bridge Mode (PON_0 bridged to LAN1) / PPPoE Half-Bridge (PPPoE address to LAN1) / back to Router; a change reboots the device
nijika halfbridge [subnet <A.B.C.D/N>|subnet none|lease <s>|ipv6 on|off|reconfigure on|off|clear|--json]   PPPoE Half-Bridge status / routed subnet / lease time / IPv6 prefix delegation / Reconfigure / clear the static leases
nijika redial [on|off|add <A.B.C.D/N>|del <A.B.C.D/N>|tries <n>|delay <s>|again|--json]   PPPoE Re-dial status / switch / wanted prefixes / maximum re-dials / delay / a new round
nijika announce [on|off|lldp on|off|mndp on|off|once]   LLDP / MNDP neighbor announcements
nijika cpu [<MHz>|default]            CPU clock status / set it (400-1200 MHz)
nijika uci [sync|diff]                /etc/config/rtk against the stock flash
nijika apply wan [n]|firewall|lan|dhcp|wlan|voip|gpon   apply the stock config to the running stack
nijika wan [list|delete <#>]          stock WAN connections (PON_<n>); delete one
nijika reset [--all]                  stock config to factory defaults (hardware settings stay); --all: overlay too
nijika banner | version | rtk [cmd]
```

## Options of `/etc/config/nijika`

| Option | Default | |
|---|---|---|
| `vendor.boa` | `hidden` | stock D-Link GUI (always running on :8080): `hidden` = router only, `lan` = LAN too |
| `vendor.console` | `1` | stock boot output on ttyS0 (`0` sends it to `logread -e rtk`) |
| `vendor.stock_log` | `5` | syslog of the stock services passed to `logread` up to this level (`5` notice = what the stock firmware keeps; `6`/`7` add the debug messages of the VoIP stack); next boot |
| `vendor.inetd` | `0` | stock telnet (port 23) |
| `vendor.lan_mgmt` | `1` | keep TCP 22/80 open on `br0` in the stock iptables |
| `vendor.live_apply` | `1` | apply stock config changes to the running stack like the stock GUI ([docs/BOA.md](BOA.md)); `0`: wait for a reboot |
| `wifi.country` | `US` | Wireless Experimental (NijikaWrt > Settings): country of both radios, written with its regulation domain to the stock configuration (flash: `HW_WLAN0_COUNTRYSTR`, `HW_WLAN1_COUNTRYSTR`, `HW_WLAN0_REG_DOMAIN`, `HW_WLAN1_REG_DOMAIN`) at every boot; a change restarts WiFi. The channel list follows it, the power regulation stays FCC ([docs/WIFI-COUNTRY.md](WIFI-COUNTRY.md)) |
| `banner.animate` | `ssh` | `always`, `ssh`, `never` (serial at 115200 is slow) |
| `banner.color` | `auto` | `truecolor`, `256`, `16`, `none` |
| `pon.cache_ttl` | `5` | PON status is read on demand (LuCI, `nijika info`, banner) and reused this many seconds |
| `doh.enabled` | `1` | Secure DNS (Services > Secure DNS) for the LAN and the router |
| `doh.upstream` | `https://b.hitoha.moe/dns-query` | list of upstream resolvers: `https://` (DoH), `tls://` (DoT), `quic://` (DoQ), `h3://`, `sdns://`, plain DNS; replaces `doh.resolver_url` (migrated on upgrade) |
| `doh.upstream_mode` | `parallel` | `parallel` (every upstream at once), `load_balance`, `fastest_addr` |
| `doh.fallback` | (none) | list of resolvers used when every upstream fails |
| `doh.bootstrap_dns` | `1.1.1.1,8.8.8.8` | plain DNS used only to look up the resolvers' host names |
| `doh.stock_port` | `5054` | port of the stock dnsmasq (127.0.0.1) while `dnsproxy` serves port 53 |
| `doh.cache` | `1` | `dnsproxy` cache on/off |
| `doh.cache_size` | `1048576` | `dnsproxy` cache, in bytes |
| `doh.cache_optimistic` | `0` | answer expired entries at once and refresh them |
| `doh.cache_min_ttl` / `doh.cache_max_ttl` | `0` | TTL limits of cached entries, in seconds (`0`: none) |
| `doh.http3` | `0` | HTTP/3 for `https://` upstreams that offer it |
| `doh.timeout` | `10` | upstream timeout, in seconds |
| `doh.ipv6_disabled` | `0` | answer AAAA lookups with no address |
| `doh.refuse_any` | `0` | refuse ANY lookups |
| `ddns.enabled` | `1` | dynamic DNS (Services > DDNS) for the enabled `ddns_host` entries |
| `ddns.interface` | `auto` | WAN whose address is published: `auto` = the default route's (`ppp0`), or an interface name |
| `ddns.ip_url` | `http://ip1.dynupdate.no-ip.com/`, `https://api.ipify.org/`, `https://ipv4.icanhazip.com/` | where the public address is asked when the WAN's is not public (CGNAT, private, reserved) |
| `ddns.check_interval` | `600` | seconds between those lookups (the WAN itself is checked every minute) |
| `ddns.force_interval` | `86400` | an unchanged address is sent again after this many seconds |
| `bridge.enabled` | not set | Bridge Mode (Quick Setup > Device Role, `nijika role bridge`): set by the role change, not by hand. Secure DNS, DDNS and WireGuard do not start while it is `1` |
| `bridge.router` | not set | list of `KEY=VALUE`: the stock configuration values from before Bridge Mode, written back by the Router role |
| `halfbridge.enabled` | `0` | PPPoE Half-Bridge (Quick Setup > Device Role, `nijika role halfbridge`): set by the role change, not by hand. Secure DNS, DDNS and WireGuard do not start while it is `1`. The LuCI menu depends on it: `1` shows Network > PPPoE Half-Bridge and hides Wireless, Port Forwarding, DMZ, UPnP, DDNS, Secure DNS and WireGuard |
| `halfbridge.router` | not set | list of `KEY=VALUE`: the stock configuration values from before PPPoE Half-Bridge, written back by the Router role |
| `halfbridge.subnet` | not set | routed subnet of the ISP, `A.B.C.D/N` (N 24-30, the network address): its addresses go to LAN1 as well, with static leases. Not set, or not valid: the PPPoE address only |
| `halfbridge.lease_time` | `300` | DHCP lease time on LAN1 in seconds: `300`, `600`, `1800` or `3600` |
| `halfbridge.dns` | not set | list: DNS servers given on LAN1, IPv4 and IPv6 (at most 4 each); not set: those of the PPPoE connection and of its DHCPv6 lease |
| `halfbridge.ipv6` | `1` | `1`: the delegated IPv6 prefix of the PPPoE connection to LAN1 (router advertisements, DHCPv6 prefix delegation); `0`: no IPv6 on LAN1 |
| `halfbridge.reconfigure` | `0` | `1`: a new PPPoE address or IPv6 prefix goes to the routers on LAN1 by DHCPv4 FORCERENEW (RFC 3203, nonce of RFC 6704) and DHCPv6 Reconfigure (RFC 8415), signed with HMAC-MD5, and LAN1 stays on while PPPoE is down (`use-reconfigure` of a RouterOS DHCP server; the router needs `allow-reconfigure`); `0`: LAN1 off while PPPoE is down |
| `redial.enabled` | `0` | PPPoE Re-dial (Network > PPPoE Re-dial, `nijika redial on`): `1`: PON_0 dials again until its address is in a wanted prefix. Not used in Bridge Mode or the Mesh Node role |
| `redial.prefix` | not set | list: wanted IPv4 prefixes `A.B.C.D/N` (N 8-32), e.g. `175.136.0.0/13`. An entry that is not valid is not used; none: no re-dial |
| `redial.max_tries` | `15` | re-dials in a row (1-100), then the last address stays until the PPPoE session ends |
| `redial.delay` | `5` | seconds between the end of the session and the next dial (3-300) |
| `wireguard.enabled` | `0` | WireGuard interface `wg0` (Services > WireGuard); peers in `wireguard_peer` sections |
| `wireguard.listen_port` | `51820` | UDP port, opened in the stock firewall (IPv4 and IPv6) |
| `wireguard.address` | `10.7.0.1/24` | the router's tunnel address(es) and subnet |
| `wireguard.private_key` | generated | at the first start when not set |
| `wireguard.mtu` | WAN MTU - 80 | 1412 with PPPoE |
| `wireguard.endpoint` | automatic | address in client configurations: the first DDNS host name, else the WAN's public IPv4, else an IPv6 address of the router |
| `wireguard.dns` | LAN address | DNS server in client configurations |
| `announce.lldp` | `1` | LLDP out of each LAN port (NijikaWrt > Settings, `nijika announce lldp on\|off`) |
| `announce.mndp` | `1` | MikroTik MNDP out of each LAN port (`nijika announce mndp on\|off`) |
| `announce.port` | not set | ports, `dev` or `dev=label` (LLDP port description); not set: the LAN ports of the device profile (`DEVICE_LAN_PORTS`) |
| `cpu.freq` | `default` | CPU clock of the four cores (NijikaWrt > Settings, `nijika cpu`): `default` (the boot speed) or 400, 625, 700, 800, 900, 1000, 1100, 1200 (MHz, the operating points of the stock device tree, all at the same core voltage, no thermal limit); a speed above the boot speed must run for 5 minutes, or the next boot sets `default` |
| `uci.tables` | `ATM_VC_TBL WLAN_MBSSIB_TBL WLAN1_MBSSIB_TBL` | chain tables mirrored into `/etc/config/rtk` |
| `firewall.spi_ipv4` | `off` | stock *IPv4 SPI Firewall*, pinned at boot: `off` (allow both ways), `on` (stock: drop new incoming), `keep` (whatever the stock GUI set) |
| `firewall.spi_ipv6` | `off` | the same for IPv6 (`off`: LAN devices reachable over IPv6) |
| `firewall.wan_ping` | `1` | answer ping from the internet (IPv4/IPv6, max 10/s): the stock remote access settings drop it; path MTU checks from outside need it |

## The stock configuration as UCI (`/etc/config/rtk`)

```
uci get rtk.mib.LAN_IP_ADDR             # any scalar of `flash all`
uci get rtk.ATM_VC_TBL_0.vid            # record 0 of a chain table
uci set rtk.WLAN_MBSSIB_TBL_0.ssid='My WiFi'
uci commit rtk && reload_config         # -> flash set WLAN_MBSSIB_TBL.0.ssid ...
nijika uci diff                         # what the next sync would write
```

The file is rebuilt from flash after boot, every 10 minutes and after each
apply: an option missing from UCI is filled in with its flash value, and
`uci delete` brings the flash value back. Only options changed in UCI since the
last sync are written, so a value the stock web GUI or TR-069 changed in the
meantime is not overwritten. Written options are applied to the running stack
the way the stock web form for them does ([docs/BOA.md](BOA.md));
`nijika uci diff` also shows which. The file holds the same secrets as
the stock configuration (PPPoE, WiFi keys) and is readable by root only.
