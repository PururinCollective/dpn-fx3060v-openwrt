# Features

This page shows the functions of NijikaWrt on the DPN-FX3060V (A1 and B1): what
NijikaWrt adds to the stock firmware, the LuCI pages and the known
limitations of stage 1.

## Functions

* **OpenWrt 25.12** userland (procd, ubus, rpcd, uhttpd, LuCI, apk, dropbear,
  htop) with a persistent overlay on a new UBI volume.
* The **stock D-Link/Realtek userland** runs untouched in a chroot at `/rtk`.
  The existing settings (`mib`/`flash`) stay the defaults, so the router works
  like the stock firmware from the first boot.
* **No vendor cloud agent**: D-Link's Alibaba Cloud IoT agent (`ccom_linkkit`:
  cloud firmware/config push, remote control) is removed from the image.
* **Stock boa kept, but hidden**: the stock stack needs the real `boa` (it starts
  the VoIP configuration server, among others). It runs on ports 8080/443 and is
  firewalled to the router itself unless `nijika boa lan` is set; LuCI owns
  port 80.
* **Secure DNS** (Services > Secure DNS) for the LAN and the router: DNS over
  HTTPS on by default with `https://b.hitoha.moe/dns-query`. AdGuard
  `dnsproxy` is the DNS server on port 53. Several upstream resolvers (DNS
  over HTTPS, TLS, QUIC, HTTP/3, DNS stamps, plain DNS) are asked in parallel
  by default (or load balance, fastest address), with fallback resolvers,
  cache settings and HTTP/3. The stock DNS server (dnsmasq) moves to 127.0.0.1 and answers only
  the ISP's own domains (voice/IMS, TR-069) and reverse lookups of private
  addresses with the ISP's DNS, so phone and remote management keep working.
* **Dynamic DNS** (Services > DDNS) in place of the stock client: the stock
  list (DynDNS, No-IP, ChangeIP, GnuDIP, Dynu, FreeDNS; DtDNS closed in 2018)
  plus freedns.afraid.org by update URL and Cloudflare (e-mail + global API
  key like ddclient, or an API token; several hosts per zone). IPv4 only,
  over HTTPS. The WAN's own address (`ppp0`) is published when it is public;
  behind carrier-grade NAT (100.64.0.0/10) or another private/reserved range
  the address the internet sees comes from a lookup service
  (`ip1.dynupdate.no-ip.com` first) and the page warns that it is shared and
  recommends IPv6. The stock `updatedd` does not run (it would publish
  100.64.x.x over plain HTTP).
* **WireGuard** (Services > WireGuard): interface `wg0` for phones, laptops
  and site-to-site links, though the stock kernel has none: NijikaWrt builds
  the module and its crypto libraries (NEON ChaCha20/Poly1305) for the stock
  5.10.70 kernel ([Kernel modules](BUILDING.md#kernel-modules-for-the-stock-kernel)).
  Peers get the access of a LAN device (router, LAN, internet through the
  WAN); the port and the tunnel are opened in the stock firewall. A new peer
  gets a key pair, preshared key and the next free address, and its client
  configuration as a QR code; the endpoint is the DDNS name, else the WAN
  address, else (CGNAT) an IPv6 address of the router.
* **Neighbor discovery (LLDP and MNDP)**: LLDP and MikroTik MNDP are sent
  out of each LAN port (LAN1-LAN4) every 30 s, and within 5 s when an
  address or the host name changes, so the switch or router on that port
  lists this router with its LAN addresses, whatever subnet they are in:
  RouterOS IP > Neighbors and Winbox (MNDP and LLDP), the LLDP neighbor table
  of other switches. Both are whole frames from a packet socket on the port,
  so they need no route; WiFi gets none. On by default, NijikaWrt > Settings
  or `nijika announce` switch each off.

  | Field | MNDP | LLDP | Value |
  |---|---|---|---|
  | MAC | MAC Address | Chassis ID (mac-address) | `br0` |
  | Address | IP Address (the primary) | Management Address, one per address | every IPv4 address of `br0` |
  | Identity | Identity | System Name | the host name (`NijikaWrt`) |
  | Platform | Platform | | `NijikaWrt` |
  | Version | Version | in System Description | the release (`r40`) |
  | Board | Board Name | in System Description | the model (`DPN-FX3060V (A1)`) |
  | Software ID | Software ID | | the running firmware bank (`bank0`) |
  | Interface | Interface Name | Port ID (interface-name) | the port (`eth0.2`) |
  | Port | | Port Description | its label (`LAN1`) |
  | Uptime | Uptime | | |
  | Capabilities | | System Caps | router, bridge, WLAN access point |

  The frames are checked byte by byte by `tests/announce_test.c`
  (`tests/run.sh announce`). No serial number or credential is sent.
* **Stock SPI firewall off**: the stock GUI's *SPI Firewall* switches (IPv4 and
  IPv6, incoming and outgoing) are set to off at every boot, so a wrong toggle
  can no longer cut the LAN off. NAT still keeps unsolicited IPv4 out; on IPv6
  every LAN device with a public address is reachable, its own firewall is what
  protects it (`firewall.spi_ipv6 on` restores the stock behaviour).
* **Stock GUI pages in LuCI**:
  * Network > PON WAN: the stock WAN connections as `PON_<n>`. Channel mode
    (Bridged, IPoE, DHCP, PPPoE, DS-Lite, 6rd), VLAN, NAT, PPPoE,
    IPv4/IPv6, port mapping (untagged) and VLAN tagging (LAN ports carrying
    the connection's VLAN tagged, so several bridged connections can share
    a port like a managed switch trunk); delete.
  * Network > LAN: tabs LAN (address, ports, IGMP snooping), DHCP server
    and DHCP lease; the page reloads after saving. DHCP lease: the stock
    Active DHCP Clients (refreshed every few seconds, *Assign IP* takes a
    client into the table) above the stock MAC-Based Assignment table (a
    fixed IP address for a MAC address, inside the DHCP pool; table size as
    the stock configuration has it, 8 in the SDK), host hints from the LAN.
  * Network > Port Forwarding and DMZ: the stock rules (table size as the
    stock configuration has it, UPnP rules shown read-only), DMZ host.
  * Network > QoS: the stock Upstream QoS Policy, Downstream QoS Policy,
    QoS Classification and Traffic Shaping pages as tabs, worded like the
    stock pages. The stock IP QoS does the work in the switch / PON
    hardware (8 queues with strict priority, WRR or CAR, rules by port,
    protocol, IP, MAC, DSCP, 802.1p or connection type, rate limits in steps
    of 512 kbit/s), so traffic keeps its hardware acceleration.
  * Network > Wireless: a tab per radio (mode incl. "no 802.11b" and
    "802.11ax only", channel, width, TX power, OFDMA, beacon/DTIM, WMM),
    main and guest SSIDs (WPA2/WPA3, PMF, 802.11r/k/v), WPS (push button,
    PIN), and EasyMesh (role; backhaul radio, 5 GHz by default and read
    back as the stock page shows it; pairing). The role is pinned at boot
    (`nijika.vendor.easymesh`, default controller): D-Link/TM's "auto" turns
    the unit into a mesh node when the WPS button is pressed without fibre
    (LAN DHCP client, no DHCP server), which only suits a spare unit. The
    agent role makes a spare unit a mesh node of another controller; a LAN
    cable between a LAN port of each unit is the wired backhaul (EasyMesh
    over Ethernet, not yet tested on hardware).
  * Services > VoIP: SIP accounts of the phone ports on the case (A1: two, a
    tab each; B1: one), primary and backup proxy.
  * Services > UPnP: the stock UPnP page (on/off, the WAN connection it
    serves) and its current port forwarding table.
  * Services > DDNS: see above; status per entry, *Update now*.
  * Services > WireGuard: see above; handshakes and traffic per peer.
  * PON > Authentication: LOID, PLOAM, device type, OLT mode.
* **Status > Overview**: System, memory and storage. System also shows the
  OLT Vendor ID (ME 131) and the VLANs the OLT provisioned with the UNI they
  apply to, PPTP or VEIP (ME 171, kept while the ONU is in O5 and read again
  after 5 minutes). Then Fibre (GPON): the
  ONT drawn with its fibre and live 1490/1310 nm light, ONU state with the
  CPU usage and clock, RX power on the class B+ window, TX power,
  temperature of the BOSA and of the CPU, the WAN connection of the default
  route and its traffic. Then the WAN connections (type, VLAN,
  addresses, status, traffic). Traffic is read from the Linux interface
  counters: flows offloaded to the hardware NAT may not be counted.
* **Footstrap theme** (the default LuCI theme):
  [luci-theme-footstrap](https://github.com/VizzleTF/luci-theme-footstrap),
  third-party code in `package/luci-theme-footstrap` (Apache-2.0). Dark and
  light mode, top bar or side menu, appearance settings in System > Footstrap.
  It needs Chrome 120, Firefox 121, Safari 17.2 or newer. Bootstrap is still
  there: System > System > Language and Style. A theme selected there is kept
  across upgrades. An upgrade from an image with the Perfect theme moves to
  Footstrap.
* **ISP management off**: the stock TR-069 client and SNMP agent do not run
  under NijikaWrt (Nijika > Settings turns them back on), so the ISP's ACS
  cannot change the stock configuration under OpenWrt. The TR-069 WAN
  connection still comes up; the stock settings, which the stock bank uses,
  are untouched.
* **UPnP limited**: when UPnP is on, a LAN device can only open ports
  1024-65535 and only to its own address (stock allows any port, to any
  host), like OpenWrt's miniupnpd. Turning it off also closes the IGD port
  the stock tool left open.
* **WiFi 6 defaults**: at first boot OFDMA is turned on, 802.11r on the main
  SSIDs (FT-PSK and FT-SAE, WPA3 included) and 2.4 GHz drops 802.11b
  (g/n/ax). The 2.4 GHz beacon interval goes from the factory 300 ms to
  100 ms, as on 5 GHz: with 300 ms beacons, WiFi scanners on clients miss
  the 2.4 GHz network (an upgrade changes it once too). Once; later
  changes stay. Band steering (prefer 5 GHz) follows
  the SSIDs: on whenever both bands share name and password. BSS colouring,
  which the stock firmware leaves off, is on per radio; so is TWT
  (Target Wake Time), which the stock driver advertises but does not
  accept. Superchannel (developer
  option): the driver's widest channel plan per radio, 5 GHz 169-177 and
  2.4 GHz channel 14. What the WiFi stack can
  and cannot do: [docs/WIFI.md](WIFI.md); countries, channels and
  transmit power limits: [docs/WIFI-COUNTRY.md](WIFI-COUNTRY.md). Router and mesh nodes
  (EasyMesh), Quick Setup > Device Role: [docs/MESH.md](MESH.md);
  other EasyMesh devices, MikroTik: [docs/MESH-INTEROP.md](MESH-INTEROP.md).
* **Clean reboot**: like the stock firmware, a reboot (and sysupgrade) first
  ends the PPPoE sessions (LCP Terminate + PADT) and releases DHCP leases, so
  the ISP accepts the next login at once, and writes the stock
  configuration still held in RAM to flash.
* **Factory reset of both halves**: System > Backup / Flash Firmware >
  Perform reset (and `firstboot`) also resets the stock configuration (WAN,
  WiFi, VoIP, LAN) to the D-Link defaults, as the stock GUI's Restore
  Default does. The hardware settings stay: MAC, PON serial, PLOAM password,
  LOID, WiFi calibration. The reset button is still the stock one: it
  resets the stock configuration only.
* **Live apply, like the stock GUI**: a change to the WAN, firewall, LAN,
  WiFi, GPON registration or VoIP takes effect at once. `rtk-apply` makes
  the same libmib calls the stock web forms make after "Apply"
  ([docs/BOA.md](BOA.md)); only a few keys (GPON serial, ONT identity)
  still need a reboot.
* **The stock configuration as UCI**: `/etc/config/rtk` mirrors the flash MIB
  (`uci get rtk.mib.LAN_IP_ADDR`, `uci get rtk.ATM_VC_TBL_0.vid`); a commit plus
  `reload_config` (or LuCI "Save & Apply") writes the changed options back
  with `flash set`.
* **Quick Setup** (top menu, next to Log out): device role (Router, Bridge
  Mode, PPPoE Half-Bridge or Mesh Node, [docs/MESH.md](MESH.md)), GPON
  serial, PLOAM, LOID, PPPoE WAN (VLAN, priority, MTU, ISP presets), WiFi
  2.4/5 GHz, the VoIP lines of the phone ports (A1: two, B1: one). A change
  of the device role (here, with `nijika role`, or the EasyMesh agent role on
  Network > Wireless) is saved and reboots the device: WAN, LAN ports, WiFi
  and the services start in the new role. The other settings are applied
  without a reboot. When the role cannot be saved, the settings before are
  written back and the device does not reboot.
* **Bridge Mode** (Quick Setup > Device Role, `nijika role bridge`): the
  Internet connection PON_0 becomes a bridged Ethernet connection on LAN1,
  untagged, for a router of the user that connects to the ISP itself
  (PPPoE login on that router). LAN2-LAN4 stay on the LAN of the device
  (192.168.0.1, DHCP server) for management, without Internet. WiFi, the
  LAN IPv6 RA server and the DHCPv6 server are off, so the router on LAN1
  receives no Router Advertisement of the device. The other WAN
  connections (VoIP, IPTV, TR-069) are not changed, except that LAN1 leaves
  their port mapping. The device has no Internet connection of its own:
  Secure DNS, DDNS and WireGuard do not run, and System > Software cannot
  reach the package feeds. Router writes back the values from before Bridge
  Mode (`nijika.bridge.router`). Not from the Mesh Node role.
* **PPPoE Half-Bridge** (Quick Setup > Device Role, Network > PPPoE
  Half-Bridge, `nijika role halfbridge`, `nijika halfbridge`): the device
  keeps the PPPoE connection PON_0, with the PPPoE and routing hardware
  acceleration of the stock stack, and gives the PPPoE address by DHCP to
  the router on LAN1, as a /32 address with the gateway 198.51.100.1 (RFC
  5737; option 121 for the gateway outside the subnet, the PPP MTU, the DNS
  servers of the PPPoE connection). The router on LAN1 has its WAN set to
  DHCP and does not run PPPoE on its CPU. PON_0 has no NAT; its address is
  taken off the PPP interface (198.51.100.1 in its place), so the device has no
  IPv4 Internet connection of its own: Secure DNS, DDNS and WireGuard do not
  run. LAN1 leaves the LAN bridge; LAN2-LAN4 stay on the LAN of the device
  for management, without Internet. 198.51.100.1 is also the management
  address from LAN1 (SSH, LuCI, ping, from the addresses of LAN1 only).
  WiFi and the IPv6 of LAN2-LAN4 (the LAN RA server and DHCPv6 server)
  are off.
  * *IPv6 Prefix Delegation* (on by default): the IPv6 prefix the ISP
    delegates to the PPPoE connection (stock DHCPv6 client) goes to the
    router on LAN1 by DHCPv6 prefix delegation, with router advertisements
    from the gateway fe80::1 (MTU, DNS). The router routes it on its own
    LANs; a router that also asks for an address (IA_NA) gets one of its
    own prefix. No NAT: the prefix is routed to the link-local address of
    the router, with the hardware acceleration. Without a router
    advertisement from the ISP, the default route goes through the PPP
    interface. With a routed subnet, each router gets a part of the prefix
    (one per address of LAN1, at most 16, at most /64), with a static lease
    per DUID that keeps its place in a new prefix of the ISP.
  * *Routed Subnet*: the subnet the ISP routes to the PPPoE connection
    (A.B.C.D/N, N 24-30, the network address): every address of it is given
    out as well (network and broadcast address included, each router gets a
    /32), so several routers share LAN1 through a switch. The first address
    a router receives stays its address (static lease) until Clear Static
    Leases or a reboot. A subnet that is not aligned (123.0.0.4/29) is not
    used: the PPPoE address only.
  * *Lease Time*: 5, 10, 30 minutes or 1 hour. A new router (new MAC
    address) receives the address once the lease of the old one expires;
    with more than 10 minutes, Clear Static Leases or reboot after a router
    is replaced.
  * PPPoE down: the switch port of LAN1 goes down, so the routers see the
    link drop and ask again when it is up; the leases are cleared (the
    static leases of a routed subnet stay). The routers get a last router
    advertisement with router lifetime 0, and their IPv6 routes go.
  * *Use Reconfigure* (off by default; `nijika halfbridge reconfigure
    on`): the DHCP servers of LAN1 act as `use-reconfigure=yes` on a
    RouterOS DHCP server. LAN1 stays on while PPPoE is down. A new PPPoE
    address reaches a router at once by DHCPv4 FORCERENEW (RFC 3203, the
    nonce of RFC 6704), a new IPv6 prefix by DHCPv6 Reconfigure (RFC 8415),
    both signed with HMAC-MD5. For a router that accepts them, such as
    `allow-reconfigure=yes` on the DHCP and DHCPv6 clients of RouterOS. A
    router that did not ask for the nonce gets LAN1 off and on at once (a
    FORCERENEW without authentication is not allowed), one that does not
    renew within 8 s of the FORCERENEW too; one that does not answer the
    Reconfigure gets the new prefix at its next renewal.
  * LuCI menu: Network > PPPoE Half-Bridge is shown in this role only.
    Wireless, Port Forwarding, DMZ, UPnP, DDNS, Secure DNS and WireGuard
    have no function in it and are not shown. Quick Setup loads the page
    again after the reboot; after `nijika role` on the CLI, log out of
    LuCI and log in again (the browser keeps the menu).
  * Router writes back the values from before PPPoE Half-Bridge
    (`nijika.halfbridge.router`). Needs PON_0 as PPPoE. Not from Bridge
    Mode or the Mesh Node role.
* **PPPoE Re-dial** (off by default; Network > PPPoE Re-dial, `nijika
  redial`): the PPPoE connection PON_0 is ended and dialed again until the ISP
  gives an IPv4 address in one of the wanted prefixes. Suggested by syahpian.
  Not yet tested on hardware.
  * *Wanted Prefixes*: `A.B.C.D/N`, N 8-32, several entries possible. The
    prefix of an address is shown at
    `https://bgp.tools/prefix-selector?ip=<address>`; the entry with the
    shortest prefix length is used, for example `175.136.0.0/13` for
    175.140.12.14. A long prefix length needs more re-dials.
  * *Maximum Re-dials* (default 15) and *Re-dial Delay* (default 5 s). After
    the last re-dial without a match the address stays. A new round starts
    when the ISP or the line ends the PPPoE session, with *Re-dial Again*
    (`nijika redial again`) and with new settings.
  * Each re-dial interrupts the Internet connection for some seconds. The
    other WAN connections (VoIP, IPTV) are not changed. The ISP selects the
    address: a match is not guaranteed, and many logins in a short time can
    make the ISP refuse the login for a while.
  * Router and PPPoE Half-Bridge roles, not Bridge Mode or the Mesh Node
    role. In PPPoE Half-Bridge the re-dials come first: LAN1 gets the PPPoE
    address when it is in a wanted prefix or the re-dials are used up. Until
    then LAN1 is off (with *Use Reconfigure*, after a session that was up:
    on, without a new address). The same applies when the ISP ends the
    session later.
* **LuCI "PON" menu**
  * *Authentication*: LOID, PLOAM password, device type, OMCI OLT mode (the
    stock GPON Settings page).
  * *ONT Identity* (shown with Nijika > Settings > Developer options):
    vendor/model/version emulation presets (from NIJIKA `emulate.sh`) and
    every identity value editable.
  * *ONT Status*: ONU state (O1..O7), RX/TX optical power, temperature,
    voltage, bias, alarms, and the OMCI provisioning: ME 131 OLT-G, ME 256
    ONT-G, ME 84 VLAN filters, ME 171 extended VLAN rules.
  * *OLT Provision*: the OMCI configuration received from the OLT: service
    flows (VLAN path, ONT action, stock WAN), ME 171 rules, the ME topology
    from T-CONT to UNI / VEIP, and upstream QoS (GEM port -> queue -> T-CONT /
    Alloc-ID). `tools/omci-capture.sh` saves the same data for a bug report.
  * A PON card on *Status > Overview*.
* **LuCI "Nijika" menu**
  * *Settings*: boa mode, live apply, vendor console logging, stock SPI
    firewall, DNS over HTTPS, banner options, CPU clock, developer options.
  * *Firmware Banks*: A/B bank status, try-once/make-default, flash an image to
    the other bank.
  * *MIB Browser*: all stock config values and chain tables, editable.
* **`nijika` CLI**: `info`, `olt`, `me`, `ploam`, `sn`, `loid`, `ont`,
  `mode`, `isp`, `boot`, `upgrade`, `mib`, `boa`, `reset`, `banner`. Stock
  tools are wrapped too: `diag`, `omcicli`, `flash`, `mib`, `nv`,
  `voipflashcmd`, `smuxctl`, `iptables`/`ip6tables`/`ebtables` (the stock
  firewall), and `rtk` opens a stock shell.
* **Animated login banner**: the NijikaWrt logo, "ft. <model>" and the project
  links, lit by a sweep from grey to cyan, blue and purple. The two rules are the ONT's
  lights: the downstream light (RX 1490 nm) flows in as a wave, then the laser
  (TX 1310 nm) sends bursts out, as GPON does. Each rule is red only while that
  light exists (live reading above -35 dBm) and grey otherwise, so the
  banner never lies about the fibre. Over SSH only by default (~1.2 s); the
  serial console gets the static version. Links: `/usr/share/nijika/banner-links`.

## Screenshots

Screenshots (LuCI mock with sample data): [banner](screenshots/banner.jpg),
[ONT Status](screenshots/luci-ont-status.jpg),
[Quick Setup](screenshots/luci-quick-setup.jpg).

## Known limitations (stage 1)

* The kernel is the stock 5.10.70 build: no nftables (`fw4`), TUN, mac80211
  or kmods from OpenWrt (WireGuard and CAKE are built for it, see above). Firewall, NAT,
  PPPoE, DHCP and WiFi are done by the stock stack, and LuCI's *Network*
  pages are intentionally not installed.
* Values written via Quick Setup/MIB are applied by the stock stack after a
  reboot.
* No link aggregation: the stock kernel has no bonding and this SoC's switch
  driver no trunking (details in `devices/dpn-fx3060v-a1/NOTES.md`).
* Kernel threads of the stock drivers resolve paths against the OpenWrt root.
  `/lib/firmware`, `/etc/serdes`, `/etc/conf`, `/config` and `/var/*` are
  mirrored into `/rtk`. A driver that reports a missing file: check this mirror
  first.
