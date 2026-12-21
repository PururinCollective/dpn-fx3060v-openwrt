![NIJK](docs/images/nijk_banner.jpg)

# NijikaWrt for the D-Link DPN-FX3060V (A1 and B1)

> **Warning:** This firmware is experimental and still in testing. The drivers
> are not fully reverse engineered yet, and the firmware does not have full
> control of the hardware. Do not install it unless the device can be
> recovered. A failed test is expected at this stage and does not mean that
> the firmware is broken: report it as a test result, with the details of the
> test.
>
> * This firmware is for the **A1** and **B1** hardware. Each revision has its
>   own image; an image refuses the other revision. Do not modify it for other
>   hardware ([Contributing](#contributing)).
> * Tests must run on a real XGS-PON/GPON OLT.
> * The support is planned to go upstream to OpenWrt once the clean room
>   reverse engineering is in place.

NijikaWrt is the OpenWrt userland for the D-Link DPN-FX3060V (A1 and B1) GPON HGU,
the Realtek RTL9607DQ "Taurus" router with a built-in ONT. It runs on the
**stock Realtek 5.10.70 kernel**, and the **stock Realtek userland** keeps
driving PON, OMCI, WAN, WiFi and VoIP from the existing configuration (MIB).

```
         _______ __ __ __ __           ________        __
        |    |  |__|__|__|  |--.---.-.|  |  |  |.----.|  |_
        |       |  |  |  |    <|  _  ||  |  |  ||   _||   _|
        |__|____|__|  |__|__|__|___._||________||__|  |____|
                   |___|     O P E N  P O N  F O U N D A T I O N
                                            ft. DPN-FX3060V (A1)

 <---------------------------------------------------------- TX 1310 nm ---
  NijikaWrt r29  |  OpenWrt 25.12.5 r33051-f5dae5ece4  |  Linux 5.10.70
  PON O5.1 operational  |  RX -14.13 dBm  |  TX 2.61 dBm  |  up 4m
 --- RX 1490 nm ---------------------------------------------------------->

```

> **Status: stage 1, experimental.** NijikaWrt runs on the A1 and the B1.
> Read [Recovery](docs/RECOVERY.md) before flashing. The A/B banks keep the
> stock firmware as a fallback.

## Features

* **OpenWrt 25.12** userland (procd, ubus, rpcd, uhttpd, LuCI, apk, dropbear)
  with a persistent overlay; the **stock D-Link/Realtek userland** runs
  untouched in a chroot at `/rtk`.
* **Stock GUI pages in LuCI**: PON WAN, LAN and DHCP, Port Forwarding and DMZ,
  QoS, Wireless (EasyMesh), VoIP, UPnP, PON Authentication, ONT Status, OLT
  Provision, Quick Setup. Changes are applied at once, as on the stock GUI; a
  change of the device role reboots the device.
* **Secure DNS** (DNS over HTTPS on by default), **Dynamic DNS**,
  **WireGuard**, **LLDP and MNDP** neighbor discovery, **PPPoE Re-dial** to a
  wanted IPv4 prefix (off by default).
* **Vendor management off**: no vendor cloud agent, TR-069 and SNMP off, the
  stock GUI hidden from the LAN, the stock SPI firewall off.
* **Footstrap theme**, the `nijika` command and an animated login banner.

The full list, the screenshots and the known limitations:
[docs/FEATURES.md](docs/FEATURES.md).

## Hardware

| Revision | Status | Profile |
|---|---|---|
| A1 | 4x GbE, stock firmware V1.x (minimum V1.1.2): supported | `devices/dpn-fx3060v-a1` |
| B1 | 2.5GbE port (RTL8221B), stock firmware V2.x (minimum V2.0.6): supported | `devices/dpn-fx3060v-b1` |

SoC, memory, flash and the revisions: [docs/HARDWARE.md](docs/HARDWARE.md).

## Quick Start

Build (Debian/Ubuntu, requirements in [docs/BUILDING.md](docs/BUILDING.md)):

```bash
git clone <this repo> && cd dpn-fx3060v-openwrt
cp /path/to/DPN-FX3060V_V1.1.2_20231108_1050_XSTP.bin stock/
./build.sh
```

The image is built for the A1 by default. For the B1, put the stock V2.0.6
firmware in `stock/` and set `DEVICE=dpn-fx3060v-b1` (`build.conf` or the
environment).

Install ([docs/INSTALL.md](docs/INSTALL.md)):

* **First install**: the image goes to the inactive bank.
  * A1: flash `-factory.bin` from the stock web GUI (*Management > Upgrade
    Firmware*).
  * B1: the web GUI of stock V2.0.6 and later accepts only images signed by
    D-Link. Install `-factory.bin` from the stock shell on the serial console,
    or over SSH with `tools/ssh-flash.py`. When telnet or SSH is hard to use
    on the original V2.0.6, use the PC tool
    [dpn-fx3060v-updater](https://github.com/PururinCollective/dpn-fx3060v-updater).
* **Update**: `-sysupgrade.bin` from NijikaWrt (`sysupgrade`, LuCI, `nijika
  upgrade`), or `-factory.bin` from the stock bank to keep the stock firmware.
* **One bank keeps the stock firmware** (at least V1.1.2 on the A1, V2.0.6 on
  the B1): `nijika boot` shows `[ OK ]`.
* **Login**: LuCI at `http://192.168.0.1/` and `ssh root@192.168.0.1`, user
  `root` with no password. Set one under *System > Administration*.

## Documentation

| Document | Content |
|---|---|
| [FEATURES.md](docs/FEATURES.md) | Functions, LuCI pages, screenshots, known limitations |
| [HARDWARE.md](docs/HARDWARE.md) | Hardware and hardware revisions |
| [BUILDING.md](docs/BUILDING.md) | Build, images, kernel modules, development tools |
| [INSTALL.md](docs/INSTALL.md) | Flashing, first boot, B1 first install, patched V2.0.6 |
| [RECOVERY.md](docs/RECOVERY.md) | Recovery |
| [CONFIGURATION.md](docs/CONFIGURATION.md) | The `nijika` command, `/etc/config/nijika`, `/etc/config/rtk` |
| [ARCHITECTURE.md](docs/ARCHITECTURE.md) | Boot sequence, chroot, path mirrors, sysupgrade, overlay |
| [BOA.md](docs/BOA.md) | Stock web forms and live apply (`rtk-apply`) |
| [FLASH_LAYOUT.md](docs/FLASH_LAYOUT.md) | MTD and UBI layout, U-Boot bank logic |
| [WIFI.md](docs/WIFI.md) | WiFi stack |
| [WIFI-COUNTRY.md](docs/WIFI-COUNTRY.md) | WiFi countries, channels and transmit power limits |
| [MESH.md](docs/MESH.md) | Router and mesh nodes (EasyMesh) |
| [MESH-INTEROP.md](docs/MESH-INTEROP.md) | Other EasyMesh devices, MikroTik |
| [PORTING.md](docs/PORTING.md) | Other hardware revisions |
| [RTKPON.md](docs/RTKPON.md) | `openwrt-rtkpon` compared with the A1 and B1 |

## Contributing

The rules are in [AGENTS.md](AGENTS.md); they apply to human contributors and
AI agents.

* **Clean room only**: no vendor source code. The stock firmware, the Realtek
  SDK, vendor binaries and anything decompiled from them are kept offline.
* **Protected defaults** (the default DNS, vendor management off, branding,
  download sources) and **documentation** (every `.md` file) are changed by
  repo members only. On a router, the DNS is set in *Services > Secure DNS*
  or with `nijika doh url <URL>`.
* **Other hardware variants** (other than the A1 and B1): talk to the author or a repo member first,
  bring the UART log of the variant and send the work back here as a pull
  request ([docs/PORTING.md](docs/PORTING.md)).
* **Shell logo and name**: the ASCII logo and the name "nijika" / "NijikaWrt"
  are not changed or removed, also in forks.
* **Forks and copies** show the attribution notice `Nijika Firmware r<n>,
  <stock version>, Open PON Foundation (project lead by Anime4000/RTL960x)`.
  Keep it.
* **Wording and file headers**: Realtek style wording, `-` instead of the em
  dash, an SPDX license identifier at the top of every source file.
* **Before a build, a pull request or an issue**: sync with this repository
  and keep the stock firmware in one bank. A major change (a new driver or
  kernel module, a tunnel) needs the UART log of a real device.

## Credits

* Anime4000: NIJIKA firmware and the [RTL960x](https://github.com/Anime4000/RTL960x) project
* OpenWrt and LuCI projects
* [VizzleTF](https://github.com/VizzleTF/luci-theme-footstrap): the Footstrap theme
* Peter-Pon: the Footstrap port and the style of the Status cards
* Realtek / D-Link for the stock firmware this builds upon (not included)
