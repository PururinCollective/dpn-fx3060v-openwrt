# Hardware

This page shows the hardware of the DPN-FX3060V and the hardware revisions
NijikaWrt builds for: the A1 and the B1.

| | |
|---|---|
| SoC | Realtek RTL9607DQ (Taurus, Cortina CA8277 based), 4× Cortex-A55 @ 1 GHz |
| RAM | 512 MiB DDR3 |
| Flash | 256 MiB SPI-NAND (MT29F2G01 / F50L2G41XA / XT26G02E / WSFVC32GBID), UBI |
| PON | GPON, Semtech GN25L95 BOSA |
| LAN | 4× GbE (internal PHYs on switch ports 0-3), USB |
| WiFi | Realtek AX (rtw/PHL driver), 2.4 + 5 GHz |
| VoIP | A1: 2× FXS (Si3228x). B1: 1× FXS (DUSLIC XS, DXS101) |
| Boot | ATF BL1/BL2/BL31 -> U-Boot 2020.01, dual bank (`sw_commit`, `sw_tryactive`) |
| Console | ttyS0 115200 8N1 |

See [docs/FLASH_LAYOUT.md](FLASH_LAYOUT.md) for the MTD/UBI layout and
the U-Boot bank logic.

## Hardware revisions

| Revision | | Profile |
|---|---|---|
| A1 | 4× GbE, stock firmware V1.x (minimum V1.1.2): supported | `devices/dpn-fx3060v-a1` |
| B1 | 2.5GbE port (RTL8221B), stock firmware V2.x (minimum V2.0.6): supported, first install from the stock shell, over SSH or with dpn-fx3060v-updater ([INSTALL.md](INSTALL.md#b1-first-install-from-the-stock-shell)) | `devices/dpn-fx3060v-b1` |

Images are built per revision (`DEVICE=` in `build.conf`) because they carry
that revision's stock kernel and device tree. The installers compare the
switch PHY IDs of the unit with the image's profile and refuse a mismatch
(`touch /tmp/nijika_force` overrides); `nijika hw` shows both.
