# D-Link DPN-FX3060V (B1): hardware notes

Facts measured on the test unit with stock firmware `DPN-FX3060V_V2.0.2`
(2024-01-14): the UART log of the stock boot from power-on (2026-12-04,
ttyS0 115200 8N1) and read-only commands on the stock shell (`diag`,
`nv getenv`, `/proc`, `/sys/class/ubi`). They back the values in
`device.conf`. The image is built from stock `DPN-FX3060V_V2.0.6`
(2024-11-21). V2.0.7 is the retail firmware.

Status: profile from the stock firmware only. No NijikaWrt boot on a B1
yet (AGENTS.md section 12: the UART log of every boot of the bring-up).

## SoC and boot

| | |
|---|---|
| SoC | Realtek RTL9607DQ "Taurus", Cortex-A55 1 GHz, Cortina NI/switch (`ca_ne`) |
| Device tree | `model = "Realtek Taurus ENG Board"` (same string as the A1), node `ext_gphy` (`realtek,ext-gphy`) |
| RAM | 512 MiB DDR3-1866, 16-bit |
| Flash | 256 MiB SPI-NAND W25N02KVZEIE (`0xefaa22`), UBI on mtd `ubi_device` |
| Boot | ATF BL1/BL2/BL31 v1.5, U-Boot 2020.01 (2024-01-14), A/B banks as on the A1 (docs/FLASH_LAYOUT.md) |
| Kernel | stock Realtek 5.10.70 (`#11 SMP Sun Jan 14 18:25:02 CST 2024` on V2.0.2), FIT image with the DTB |

## Flash layout

Same partitions and U-Boot environment as the A1, but smaller rootfs volumes:

* `mtdparts=ca_spinand_flash:2048K(boot),256K@0x280000(env),256K@0x2C0000(env2),256K@0x300000(static_conf),251648K@0x340000(ubi_device)`
* U-Boot environment: `pfl_kernel1_sz=pfl_kernel2_sz=0x600000`,
  `pfl_rootfs1_sz=pfl_rootfs2_sz=0x4600000`, `pfl_fdt1_sz=pfl_fdt2_sz=0x40000`,
  `pf1_apps_sz=0x3000000`, `bootcmd` with `sw_tryactive` / `sw_commit` /
  `sw_active`, bank 0 boots `root=31:8`, bank 1 `root=31:11`.
* UBI volumes (`/sys/class/ubi/ubi0_N/data_bytes`, LEB 126976 bytes):
  `ubi_Config` 10539008, `ubi_DTB0`/`ubi_DTB1` 380928, `ubi_k0`/`ubi_k1`
  6348800, `ubi_r0`/`ubi_r1` **26284032 (207 LEBs, 25 MiB, not the
  0x4600000 of `pfl_rootfs*_sz`)**, `ubi_framework1`/`ubi_framework2`
  8507392, `ubi_apps` 50409472; 788 free erase blocks (about 95 MiB).
* The NijikaWrt rootfs (about 28.5 MB) does not fit a 25 MiB `ubi_r`. The
  factory installer grows the target bank's `ubi_r` to `DEVICE_ROOTFS_MAX`
  (0x4600000, the A1 size) with the stock `ubirsvol` before writing, when
  enough erase blocks are free. A first install from stock V2.0.2 without
  this failed with status 3 (rootfs too big), nothing written.
* Test unit: `sw_version0=sw_version1=DPN-FX3060V_V2.0.2` (both banks
  older than the B1 minimum V2.0.6).

## Ethernet

| switch port | Linux | PHY ID (page 0 reg 2/3) | notes |
|---|---|---|---|
| 0 | `eth0.2` | `0x001C 0xCAC4` | internal GbE PHY, in `br0` |
| 1 | `eth0.3` | `0x001C 0xCAC4` | internal GbE PHY, in `br0` |
| 2 | `eth0.4` | `0x001C 0xCAC4` | internal GbE PHY, in `br0` |
| 3 | `eth0.5` | `0x001C 0xCAC4` | internal GbE PHY, in `br0` |
| 4 | `eth0.7` | `0x001C 0xC849` | RTL8221B-VB at MDIO address 7, HiSGMII/SGMII; not configured by stock V2.0.2 |
| 5 | `eth0.8` | `0x001C 0xC849` | reads the same PHY as port 4 |
| 6 | `eth0.6` | `0xFFFF 0xFFFF` | XFI 10G SerDes, no PHY |

* UART log: `extGphy: detect Eth PHY RTL8226B at PHY addr 7`,
  `Set port 4 as HiSGMII/SGMII (Default 1G)`, `Set port 6 as XFI (10G)`,
  `PHY chip: RTL8221B-VB (id= 0xc849)`.
* The labels LAN1-LAN4 for switch ports 0-3 follow the A1; not yet checked
  with one cable per port on the B1.
* Open point: which port on the case the 2.5GbE PHY drives, and how the stock
  stack uses it (V2.0.2 leaves `eth0.7` down and out of `br0`).

## PON

* GPON, Semtech GN25L95 BOSA (`rtkbosa: SEMTECH GN25L95 is Found`), no
  EEPROM.
* PON SerDes from `/etc/serdes/pon_serdes_gpon_B.txt` (reversion B).

## WiFi and voice

* Two PCIe WiFi chips: `10ec:c852` (bus 0000) and `10ec:0192` (bus 0001),
  `rtw` PHL driver.
* FXS: DUSLIC XS (`DUSLIC XS device driver, version 1.3.1.0`), TAPI 4.17.
