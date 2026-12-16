# openwrt-rtkpon: open OpenWrt target for the RTL9607DQ

This page describes an external project that runs OpenWrt with a mainline
Linux kernel on the RTL9607DQ "Taurus", the SoC of the DPN-FX3060V A1 and B1.
It is the reference for a later NijikaWrt stage without the stock Realtek
kernel, the Realtek LUNA SDK and the stock vendor stack (docs/ARCHITECTURE.md,
"Goals": "Rewriting those drivers for an OpenWrt kernel is a later stage").

Nothing of this project is in this repository. This page records what it
provides, what matches the DPN-FX3060V, what does not, and what has to be
checked on a real unit before any of it is used.

## Source

| | |
|---|---|
| Repository | `github.com/AliLostInTheDark/openwrt-rtkpon`, branch `vsol-rtkpon` (default) |
| Author | Ifran Ali (AliLostInTheDark) |
| Commit reviewed | `1964565dd880c1920f2c5cc5eb684f8723a72df1` (2026-12-08) |
| Base | OpenWrt, Linux 6.18, musl, LuCI, `apk` |
| Board | VSOL HG325AX30 (`target/linux/taurus`, subtarget `rtl9607dq`) |
| Device guide | `docs/hg325ax30/README.md` in that repository |
| Status (author, 2026-12-08) | Daily use on GPON (Airtel Fiber); the code is under rewrite and is updated in the repository after testing; WiFi is expected to take months more |

The same repository also has a target for the RTL9601D (`realtek-luna/taroko`,
VSOL V2802RH, bridge ONU, MIPS RLX). That target uses vendor-derived drivers and
does not apply to the DPN-FX3060V.

## Hardware compared

The HG325AX30 is built on the same Taurus reference design as the
DPN-FX3060V. The B1 is the closest match: the 2.5GbE PHY sits on the same
switch port and MDIO address.

| | VSOL HG325AX30 | DPN-FX3060V A1 | DPN-FX3060V B1 |
|---|---|---|---|
| SoC | RTL9607DQ, 4x Cortex-A55 | RTL9607DQ | RTL9607DQ |
| RAM | 512 MiB DDR3 (BL2: DDR3-1866, BGA15 package) | 512 MiB DDR3 | 512 MiB DDR3-1866, 16-bit |
| Flash | 128 MiB SPI-NAND (FM25S01A) | 256 MiB SPI-NAND | 256 MiB SPI-NAND (W25N02KV) |
| `static_conf` | 0x300000, 256 KiB | 0x300000, 256 KiB | 0x300000, 256 KiB |
| `ubi_device` | 0x340000, 0x7c00000 | 0x340000, 251648 KiB | 0x340000, 251648 KiB |
| PON | GPON, Semtech GN25L95 | GPON, Semtech GN25L95 | GPON, Semtech GN25L95 |
| LAN (GbE) | 3x internal PHY (`port0`-`port2`) | 4x internal PHY (switch ports 0-3) | 4x internal PHY (switch ports 0-3) |
| LAN (2.5GbE) | RTL8221B, `port4`, MDIO address 7, `2500base-x` | none | RTL8221B, switch port 4, MDIO address 7, HiSGMII |
| WiFi 5 GHz | RTL8852CE (`10ec:c852`), PCIe 0 | RTL8852CE | RTL8852CE (`10ec:c852`), PCIe bus 0000 |
| WiFi 2.4 GHz | RTL8192XB (`10ec:0192`), PCIe 1 | RTL8192XB | RTL8192XB (`10ec:0192`), PCIe bus 0001 |
| Voice | 1 FXS, MaxLinear DXS (PEF32001) on SSP and SPI | 2 FXS | 1 FXS, DUSLIC XS (DXS101) |
| Console | UART, 115200 8N1 | ttyS0, 115200 8N1 | ttyS0, 115200 8N1 |

Sources: the HG325AX30 device tree (`dts/rtl9607dq-vsol-hg325ax30.dts`) and
BL2 DDR code of the repository; `devices/dpn-fx3060v-a1/NOTES.md`,
`devices/dpn-fx3060v-b1/NOTES.md` and docs/FLASH_LAYOUT.md for the DPN-FX3060V.

## What the project provides

### Kernel (`target/linux/taurus`)

| Part | Use for NijikaWrt |
|---|---|
| Cortina NI Ethernet with DSA (`cortina-ni*`, `tag_cortina`) | LAN ports as `lan1`-`lan4` DSA ports instead of the port-tagged `eth0.2`-`eth0.5` of the stock `ca_ne` driver |
| GPON MAC, PLOAM, BOSA, DDM (`cortina-gpon*`, `drivers/net/gpon`) | GPON without the stock `diag rt_gpon` and the stock PON modules |
| xPON core and OMCI netlink family (`net/xpon`) | Kernel side of the open OMCI responder |
| Hardware flow offload (`cortina-ppe`) | IPv4 NAT over PPPoE and IPoE through nftables flowtables (`fw4`) |
| SoC drivers: GPIO, QSPI, UART, PCIe, USB PHY, watchdog, I2C, pin control, LED, thermal, CPU frequency, RNG, OTP, crypto | Everything the board needs outside the network engine |
| `rtw89` with board fixes, an RTL8192XB port | Open WiFi through `mac80211` and `hostapd`, the same chips as the A1 and B1 |
| ASoC SSP and SLIC SPI driver | FXS through `uvoice` / `udsp` |

### Userland

* `package/utils/xpon`: `omcid` (OMCI responder in userspace, OLT profiles
  for Nokia/ALCL, Huawei, ZTE, FiberHome, Dasan, Genexis), `xpon-agent`,
  `luci-app-xpon`, `omcictl`, `xpon-report`.
* `package/telephony/uvoice`, `package/telephony/udsp`: SIP and SLIC stack.
* `package/utils/cwmpd`: TR-069 client (not tested against an ACS).

### Boot chain

* `package/boot/arm-trusted-firmware-taurus`: TF-A v2.14 BL2 and BL31. BL2
  trains the DDR3 itself (DDR3-1866, size detected) and counts boots for the
  slot fallback. BL31 provides PSCI for the four cores and SiP calls for the
  OTP and the chip identification.
* `package/boot/uboot-taurus`: U-Boot 2026.10 (BL33), environment in UBI,
  TFTP and USB recovery.

## Boot ROM and boot area

Facts from the HG325AX30 (device guide, device tree, and the author):

* The mask ROM (BL1) reads a GPT at offset 0x0 to find two FIP slots, `fip0`
  (0x40000) and `fip1` (0x100000), 768 KiB each, followed by `boot_rest`
  (0x1c0000, 256 KiB). Together they are the first 2 MiB of the flash.
* BL1 has no other recovery path. When both `fip0` and `fip1` are broken, the
  unit boots no more, and only an SPI-NAND programmer brings it back (WSON8
  8x6 mm clip; flashrom does not support SPI-NAND, SNANDer does).
* The HG325AX30 has no root key burnt in its OTP, so BL1 accepts a FIP signed
  with any key.

On the DPN-FX3060V the first 2 MiB are the stock `boot` partition (mtd0,
`taurus_spi_nand_loader.img`, docs/FLASH_LAYOUT.md). The same GPT and FIP split
inside it is likely (same SoC and reference design) but not confirmed from a
DPN-FX3060V UART log or flash dump. NijikaWrt never writes mtd0
(docs/RECOVERY.md); that rule is what keeps the boot ROM path safe.

## Differences that block a direct use

| Point | HG325AX30 build | DPN-FX3060V rule or fact |
|---|---|---|
| Firmware banks | One OpenWrt image; the first install removes the stock volumes (`ubi_k0`/`ubi_k1`, `ubi_r0`/`ubi_r1`, `ubi_Config`, ...) | One bank always keeps the stock D-Link firmware (AGENTS.md section 10); `ubi_Config` stays |
| Bootloaders | Both FIP slots replaced by TF-A v2.14 and U-Boot 2026.10 | NijikaWrt never writes the boot area; the stock U-Boot 2020.01 selects the bank (`sw_commit`, `sw_tryactive`) |
| Secure boot | No root key in the OTP | Not known for the DPN-FX3060V. With a D-Link root key burnt in, BL1 refuses an unsigned FIP in both slots: no boot, programmer only |
| Flash size | 128 MiB, `ubi_device` 0x7c00000 | 256 MiB, `ubi_device` 251648 KiB |
| Factory data | `static_conf`: base MAC at 0x8 (6 bytes), BOSA calibration at 0x100 (0x400 bytes) | `static_conf` at the same offset; its content layout not yet compared |
| GPON SerDes | One table generated from `pon_serdes_gpon.txt` (`RL6706_P7_GPON_20220321`) | B1 stock loads `/etc/serdes/pon_serdes_gpon_B.txt` (revision B); the A1 table not yet compared |
| OTP and chip identification | Through SiP calls of its own BL31 | The stock BL31 (ATF v1.5) stays; whether it answers these calls is not known, so the drivers that use them stay off until checked |
| Reserved memory | `ne_noncache` 0x09000000 (0x1a50000), `ne_cache` 0x0bc48000 (0x10000), TF-A 0x0ffc0000 | Compare with the stock DPN-FX3060V device tree (`ubi_DTB<n>`) |
| LAN ports | 3x GbE and lan4 at 2.5GbE | A1: 4x GbE. B1: 4x GbE and the 2.5GbE port |
| FXS | 1 channel | A1: 2 channels. B1: 1 channel |
| License of the code | GPL-2.0, partly derived from GPL sources released by Cortina-Access (`aal_*`, CA77xx drivers); the GPON SerDes table is generated from a vendor file; BL2 DDR code partly from Realtek ameba-rtos (Apache-2.0) | AGENTS.md section 1: no vendor source code in this repository |

## Path for the A1 and B1 that keeps a stock bank

The stock U-Boot already boots a FIT kernel from `ubi_k<n>`, a device tree
from `ubi_DTB<n>` and a root file system from `ubi_r<n>` of the selected
bank. A mainline build can use the same bank slot as NijikaWrt today:

1. Leave mtd0 (the boot area, both FIP slots), `env`/`env2`, `static_conf`,
   `ubi_Config` and the stock bank untouched. No TF-A, no new U-Boot.
2. Kernel: Linux 6.18 with the `taurus` patches, as a FIT for the stock
   U-Boot, in `ubi_k<n>` (at most `DEVICE_KERNEL_MAX`, 0x600000). Device tree
   for the DPN-FX3060V A1 or B1 in `ubi_DTB<n>` (at most 0x40000).
3. Command line: the stock U-Boot passes `ubi.mtd=4 root=31:8|11` and its
   `mtdparts`. The project carries a command line override for arm64
   (`901-arm64-of-add-CMDLINE_OVERRIDE-support.patch`); the root file system
   comes from `ubi_r<n>` (squashfs or EROFS) and the overlay from
   `rootfs_data` (UBI volume 120, as in docs/FLASH_LAYOUT.md).
4. Keep the A/B handling of docs/FLASH_LAYOUT.md: `nv` replaced by
   `fw_setenv` on `env`/`env2`, the trial boot and the commit after a good
   boot, `nijika boot` for the bank switch.
5. Keep the hardware guard: `DEVICE_PHY_IDS` and `DEVICE_STOCK_MATCH` are read
   with the stock `diag`, which a mainline image does not have; the guard
   needs a new read path (MDIO through `phytool` or the DSA driver) before
   such an image is installed.

A failed mainline kernel then costs a trial boot: the 60 s watchdog of
`boot_by_tryactive` and `sw_commit` bring back the stock bank, as for
NijikaWrt today. The boot area is never at risk.

## Checklist before a port

Each point needs the UART log of the unit (AGENTS.md sections 3, 11 and 12):

1. Stock boot log from power-on (A1 and B1): BL1 and BL2 messages, the FIP
   slot booted, DDR type and speed, ATF version.
2. Read-only dump of mtd0 (`boot`) on a unit: confirm the GPT, `fip0`,
   `fip1` and `boot_rest`. Do not write it.
3. Secure boot state of the OTP: whether a root key is burnt in. Until this
   is known, no FIP is written to a DPN-FX3060V.
4. `static_conf` layout: base MAC offset and the BOSA calibration block
   compared with the HG325AX30 (0x8 and 0x100).
5. GPON SerDes table of the A1 and the B1 (`/etc/serdes/`) compared with the
   table in `cortina-gpon-serdes.h`.
6. Reserved memory and fixed addresses of the network engine in the stock
   device tree.
7. Switch port to front port mapping and the B1 2.5GbE port (open point in
   `devices/dpn-fx3060v-b1/NOTES.md`).
8. Second FXS channel on the SLIC (A1).
9. Code origin: decide with the repo members how vendor-derived GPL code and
   generated vendor tables relate to AGENTS.md section 1 before anything of
   the project is used in or by this repository. A separate target built from
   that repository is an option that keeps this repository free of it.

## Where changes go

Changes to the `taurus` target itself (drivers, device trees) go to that
repository. The NijikaWrt side (device profile, A/B handling, hardware guard)
stays here and follows AGENTS.md section 3 and docs/PORTING.md.
