# D-Link DPN-FX3060V (B1): hardware notes

Facts measured on the test unit with stock firmware `DPN-FX3060V_V2.0.2`
(2024-01-14): the UART log of the stock boot from power-on (2026-12-04,
ttyS0 115200 8N1) and read-only commands on the stock shell (`diag`,
`nv getenv`, `/proc`, `/sys/class/ubi`). They back the values in
`device.conf`. The image is built from stock `DPN-FX3060V_V2.0.6`
(2024-11-21). V2.0.7 is the retail firmware.
The differences are listed in "Stock V2.0.7 against V2.0.6".

Status: supported. NijikaWrt r49 and r50 booted on the test unit (2026-12-04,
UART logs kept for the pull request, AGENTS.md section 12). Test unit now:
bank 0 NijikaWrt r50 (committed), bank 1 stock `DPN-FX3060V_V2.0.6`.

## First install

* The web GUI of stock V2.0.6 verifies an RSA-2048 signature on the uploaded
  image (256-byte trailer) before it runs `fwu.sh`. A NijikaWrt image fails:
  `EVP_DigestVerifyFinal failed`, `Firmware signature verified failed, skip
  upgrading`, GUI `Update firmware failed!(Invalid file)`. Stock V2.0.2 has
  no such check (its web GUI ran `fwu.sh`), but a V2.0.2 stock bank is below
  the B1 minimum V2.0.6.
* The check is in the web server `bin/boa`, function `rtk_fwu_verify_fw`
  (observed): it reads `/etc/fwu_cert.pem` (a D-Link certificate), computes
  SHA-256 over the image, and calls `EVP_DigestVerifyFinal` on the 256-byte
  trailer. It returns 0 on a valid signature, and the upload handler refuses
  the image when it returns non-zero. The MeshController image name skips the
  check (`strstr`). `tools/patch-stock-sig.sh` rewrites the function entry to
  `mov w0, #0; ret` (aarch64) on the builder's offline stock image, so the
  patched firmware accepts any uploaded image through the web GUI. The patched
  image carries no valid signature of its own: install it from a stock
  firmware that does not verify the signature (V2.0.2 and earlier), or over
  SSH (`tools/ssh-flash.py`), which runs `fwu.sh` from the stock shell and
  does not reach the web server check.
* The stock web GUI enables SSH on *Advance -> Remote Access*: the page
  `/rmtacc.asp` posts `/boaform/formSAC`, the Secure Shell(SSH) LAN boxes are
  `l_ssh` (IPv4) and `l_ssh6` (IPv6), value 1 (WAN `w_ssh` / `w_ssh6`, ports
  `w_ssh_port` / `w_ssh_port6` default 22). The web GUI and SSH share the user
  name and password, and boa authenticates with HTTP Basic (no login form).
  When SSH does not answer, `tools/ssh-flash.py` reads that page, ticks the
  SSH LAN boxes for IPv4 and IPv6, posts the form (with the `postSecurityFlag`
  checksum boa checks) and retries SSH. The boa form handler has no
  "passwords not factory default" guard (that check is in the page script
  only), so the enable works on a default-password unit.
* Web GUI login (`/admin/login.asp` posting `/boaform/admin/formLogin`): boa
  authenticates by client IP, not a cookie; after a good login the client IP
  reaches the GUI pages. The login page posts `encodePassword =
  base64(password)` (standard base64) and disables the plain `password` field,
  so only the base64 value is sent; the server base64-decodes it
  (`BOA_AUTH_WEB_PASSWORD_ENCRYPT`) and compares the plaintext. `username` and
  `save=Login` and the `postSecurityFlag` checksum go with it. Three bad logins
  lock the login for about one minute. The web GUI uses the same account as SSH
  (`tmadmin` / `Adm@<last4 MAC>`, verified on the test unit); `ssh-flash.py`
  still takes `--web-user` / `--web-password` in case they are changed.
* SSH install verified (2026-12-05): `tools/ssh-flash.py` logged in as
  `tmadmin` / `Adm@7E45`, copied the patched V2.0.6 over HTTP, ran the stock
  `fwu.sh` for the inactive bank 0, set `sw_tryactive 0` / `sw_updater ssh`
  and rebooted; the unit booted bank 0 (`root=31:8`) and `fw_loaded.sh`
  committed it (`sw_active`/`sw_commit` both 0, `sw_tryactive` back to 2,
  `sw_updater` cleared). SSH survived the reflash because the MIB
  configuration is in the shared `ubi_Config` volume, not per bank.
* Stock SSH facts the tool handles: the stock dropbear presents an ssh-rsa
  (SHA-1) host key with SHA-1 key exchange and CBC ciphers, so paramiko 3.x
  is required (paramiko 4 and later removed ssh-rsa and cannot connect). The
  stock `fwu.sh` reads `md5.txt` from its working directory, so it is
  extracted next to `fwu.sh` before the installer runs.
* First install: `fwu.sh` from the stock shell (docs/INSTALL.md, "B1 first install
  from the stock shell"). Stock console: login, then the D-Link CLI `>`, `sh`
  for the shell; the console logs out after an idle time.
* Stock V2.0.6 busybox 1.22.1: interactive `tftp` client (`binary`, `get`,
  `quit`), no `wget`, no `sort`, `df` without `-h`, `tail` without `-1`.
* `nv setenv sw_updater nijika` before the reboot: the stock `fw_loaded.sh`
  then commits the trial bank (`sw_updater is nijika`, `sw_active and
  sw_commit are different and updater is NOT OMCI`). Without it the trial
  bank is not committed and the next reboot returns to the stock bank.

## First boot

* r49: kernel, procd and the vendor stack up, LuCI on 192.168.0.1, `nijika
  hw` matches the profile. The overlay did not mount: `/dev/ubi0_120` did not
  exist when `mount_root` ran (error -22), so `/etc` was read-only. Fixed in
  r50: preinit `75_nijika_rootfs_data` creates the device node from
  `/sys/class/ubi/ubi0_120/dev`.
* r50: `mount_root: switching to ubifs overlay`, `/overlay` UBIFS 48 MiB
  (`rootfs_data`), bank 0 committed by `fw_loaded.sh`, PON O5.1, RX -13.84
  dBm, TX 2.62 dBm.
* Open point: stock rc3 calls `/bin/checkomci`, which the B1 rootfs does not
  have (`/etc/nijika/rc.d/rc3: line 7: /bin/checkomci: not found`); OMCI
  reaches O5.1 without it.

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
* Test unit before the bring-up: `sw_version0=sw_version1=DPN-FX3060V_V2.0.2`
  (both banks older than the B1 minimum V2.0.6); bank 1 was then flashed with
  stock V2.0.6.
* `ubi_r0` of the test unit is now 73519104 bytes (grown by the installer).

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
  `rtw` PHL driver. The A1 UART log shows the same two chips
  (`hal_cfg_fw_8852c`, `hal_cfg_fw_8192xb`, module `rtk_wifi6`).
* `wlan0` is 5 GHz (RTL8852CE, `WLAN_PHY_BAND_SELECT=2`), `wlan1` is
  2.4 GHz (RTL8192XB, `WLAN1_PHY_BAND_SELECT=1`). NijikaWrt r50 on the test
  unit: both hostapd instances `state=ENABLED`, beacons sent on both radios
  (`/proc/net/rtk_wifi6/wlan*/bcn_stats`), all wlan interfaces in `br0`;
  5 GHz on channel 36 at 160 MHz, 2.4 GHz at 20 MHz with
  `WLAN1_CHANNELWIDTH=1` and `WLAN1_11NCOEXIST=1` (20/40 coexistence).
* WiFi defaults of the profile (`DEVICE_WIFI_MODE`, `DEVICE_WIFI_WIDTH`,
  written once by `post-boot.d/35-wifi-defaults`, step 3): 802.11ax only
  (`WLAN_BAND` 128) on both radios, OFDMA on, 160 MHz on 5 GHz, 40 MHz on
  2.4 GHz with `WLAN1_11NCOEXIST=0` (libmib then forces 40 MHz,
  `force_2g_40m`). BSS colouring is on by default for every device.
* Transmit power: the `rtw` PHL driver (`g6_wifi_driver`) sets the per-packet
  power to the minimum of three inputs - the per-rate calibration power (EFUSE
  power-by-rate, the `HW_WLAN0_TX_POWER_*` tables), the regulatory limit
  (`TXPWR_LMT.txt`, selected per domain or country code by the
  `txpwr_lmt_index` MIB), and the user scale. The only transmit power option
  the stock stack exposes is the scale `WLAN_RFPOWER_SCALE` /
  `WLAN1_RFPOWER_SCALE` (per radio, MIB `txPower`), default 0 (100%); it
  attenuates below the calibrated level only and has no value above 100%. The
  `HW_WLAN*_TX_POWER_*` bytes are fixed-point calibration power indices (scaled
  by `txgi_pdbm` in the driver), not dBm. Observed in the Realtek LUNA SDK
  (AGENTS.md sections 1 and 12).
* The stock stack does not expose an absolute transmit power in dBm: the web
  GUI field is the percentage scale above, not the dBm value some ceiling
  access points present. The maximum transmit power is the EFUSE-calibrated
  level; no configuration raises it above the calibration or to a fixed 24 dBm
  or 30 dBm. Output is bounded further by the front-end module (RTK66587 on
  5 GHz, RTK66287 on 2.4 GHz) and by the regulatory EIRP limit; a level above
  the calibrated range reduces 802.11ax modulation quality and usable range.
  Not measured on the test unit.
* FXS: one phone port (TEL) on the case, DUSLIC XS
  (`DUSLIC XS device driver, version 1.3.1.0`), TAPI 4.17. The kernel finds a
  single-channel SLIC (`Initialize Intel slic(0) dxs101 successfully`,
  `/proc/voip/ch0` only); the stock configuration still has two SIP lines
  (`DEVICE_FXS_PORTS=1`: LuCI shows the first).

## Stock V2.0.7 against V2.0.6

Read from bank 0 of a B1 unit running V2.0.7 (`/etc/version`:
`DPN-FX3060V_V2.0.7 -- Tue Feb 25 17:10:32 CST 2025`) and compared offline
with the V2.0.6 package (2024-11-21). The behaviour below is derived from the
binaries; it was not tested on the unit. The minimum stock version stays
V2.0.6.

| Part | V2.0.7 |
|---|---|
| Device tree | identical |
| Kernel | 5.10.70, `.config` identical, code changed (below); one more exported symbol (`resetSSP`), none removed |
| Root filesystem | 17 files changed, none added or removed, same modes and owners |
| `fwu.sh` | not in the flash, not compared |

* Build date or version string only: `busybox`, `diag`, `mldproxy`, `obuspa`,
  `rtkbosa`, `rtl8221b`, `libcrypto.so.1.1`, `libulockmgr.a`, `ca-plat-kernel.ko`,
  `rtk_wifi6.ko` (the WiFi driver code is the same).
* Kernel, voice: new function `resetSSP` (maps a register block, reports
  `DMA_SEC_SSP_SPARE: ioremap failed!` on error), called once at the end of
  the deferred kernel initialization, next to the SLIC and SSP code.
* Kernel, bridge: `ebt_broute`, the hook of the ebtables `broute` table, is
  smaller (300 to 176 bytes). The effect was not determined.
* `libmib.so`, firewall: the `broute` DROP rules of port forwarding and NAT
  loopback go to a chain of their own instead of `BROUTING`. `setupFirewall`
  creates the chain (policy RETURN) and links it from `BROUTING`,
  `setupPortFW` flushes it, `cleanAllFirewallRule` removes it.
* `libmib.so`, other: the MIB request functions (`mib_lock`, `mib_load`,
  `mib_set`, ...) clear the message buffer first; `rtk_intf_get_intf_by_ip`
  limits the command length and compares the start of the interface name; new
  export `remove_trailing_newline`.
* `monitord` also restarts `udhcpd` and `boa` when they stop; `startMonitord`
  in `libmib.so` adds `boa` to the monitored processes.
* `boa`: the list of login sessions is doubly linked and an expired entry is
  removed without use of the freed entry; more buffers are cleared before use;
  a `popen` stream is closed with `pclose`. The HTTP authentication function
  changed as well and was not analysed.
* `cwmpClient` (TR-069): not stripped, with debug information (2.0 MB to
  4.6 MB); the HTTP parser clears its buffer and checks a pointer before use.
* `startup`: return values only.

NijikaWrt: `scripts/extract-stock.sh` accepts V2.0.7, `scripts/patch-vendor.sh`
gives the same result as on V2.0.6, and `tools/patch-stock-sig.sh` finds the
signature check. An image built from V2.0.7 was not flashed.
