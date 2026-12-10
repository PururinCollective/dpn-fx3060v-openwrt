# Building

This page describes how to build the NijikaWrt images, the kernel modules for
the stock kernel and the development tools.

Requirements (Debian/Ubuntu): `bash curl tar zstd xz-utils make fakeroot
squashfs-tools python3` and [uv](https://docs.astral.sh/uv/) (or a `zig`
binary, see `ZIG` in `build.conf`). OpenWrt comes from the official
ImageBuilder (armsr/armv8, aarch64), and the kernel and vendor stack come
from the stock firmware. The only compiled part is the small `rtk-apply`
helper ([docs/BOA.md](BOA.md)): `zig cc` builds it for the stock glibc
2.30; uv fetches zig 0.15.2 from PyPI (about 90 MB, once) on first use.

```bash
git clone <this repo> && cd dpn-fx3060v-openwrt
cp /path/to/DPN-FX3060V_V1.1.2_20231108_1050_XSTP.bin stock/
./build.sh
```

`bin/` then holds two images built from the same kernel, dtb and rootfs
(about 28 MB each; the rootfs is about 24 MB of the 70 MB available), plus
`sha256sums`:

| Image | Format | Flash with |
|---|---|---|
| `NijikaWrt-r<N>-25.12.5-dlink_dpn-fx3060v-a1-factory.bin` | stock D-Link tar: `fwu.sh dtb kimage rootfs fwu_ver hw_ver md5.txt` | the **stock D-Link web GUI** (first install) |
| `NijikaWrt-r<N>-25.12.5-dlink_dpn-fx3060v-b1-factory.bin` | same format | the **stock shell on the serial console** (first install, [B1 install](INSTALL.md#b1-first-install-from-the-stock-shell)) |
| `NijikaWrt-r<N>-25.12.5-dlink_dpn-fx3060v-a1-sysupgrade.bin` | OpenWrt NAND sysupgrade tar: `sysupgrade-dlink_dpn-fx3060v-a1/{CONTROL,kernel,root,dtb}` + fwtool metadata | **NijikaWrt**: `sysupgrade`, LuCI, `nijika upgrade` |

Steps can be run on their own: `./build.sh fetch stock kmod rootfs assemble
firmware`, plus `clean` and `distclean`. Versions, branding and the package
selection live in [`build.conf`](../build.conf).

## Kernel modules for the stock kernel

The stock 5.10.70 kernel has no WireGuard and no CAKE qdisc. `./build.sh
kmod` ([scripts/build-kmod.sh](../scripts/build-kmod.sh)) builds them as
modules, with the crypto libraries WireGuard selects, so that the stock
kernel loads them:

* **Source**: the kernel tree of the Realtek Luna SDK, which D-Link's kernel
  is built from. Point `KERNEL_SDK` at its `rtl819x` directory (default
  `/opt/Realtek_LUNA_SDK_Ubuntu-14-04/rootfs/root/SDK/rtl819x`: the SDK VM
  disk mounted read-only with `luna-sdk-mount.sh`). It is needed once: the
  prepared tree is kept as `dl/linux-5.10.70-rtk.tar.zst`. Without it the
  step is skipped and the image has no WireGuard and no CAKE.
* **Config**: the stock kernel's own (`IKCONFIG` from the stock `kimage`)
  plus `KMOD_CONFIG` as modules; the step stops if anything built into the
  kernel would change.
* **Compiler**: gcc 10.2 like the stock kernel's (Realtek ASDK64 10.2.0):
  Bootlin's `aarch64--glibc--bleeding-edge-2020.08-1` toolchain,
  downloaded once (127 MB, sha256 in `build.conf`). Extra host tools: `perl
  bc rsync`.
* **Checks**: `modpost` resolves every symbol against the stock kernel's
  exports ([scripts/ksymtab.py](../scripts/ksymtab.py) reads them from its
  `__ksymtab`), and the vermagic must equal the stock modules'.
* **In the image**: `/usr/lib/nijika/kmod/5.10.70/` with `modules.load`
  (all of them, dependencies first) and a load list per feature,
  `wireguard.load` and `sch_cake.load`, so a feature loads only its own
  modules.

The tree, config and compiler reproduce the stock kernel's ABI: stock
modules built from the same sources (`nf_conntrack_ftp/tftp/pptp`,
`nf_nat_ftp`, Realtek's `ebt_mark2`/`xt_mark2`/`xt_connmark2`) come out
instruction for instruction identical to D-Link's, `cfg80211` except for
D-Link's own WiFi changes.

D-Link's firmware is not redistributable and is never committed. The build
reuses its `kimage`, `dtb` and `rootfs`.

## Development

* `tools/banner-preview.sh`: render the login banner on a PC
  (`COLOR=truecolor STATE=O3 RX=-28.4 tools/banner-preview.sh`; no fibre:
  `STATE=O1.1 LOS=1 RX=-inf TX=-inf`, no reading yet: `NODATA=1`).
* `tools/luci-mock/server.py`: run the LuCI app in a browser against
  synthetic data (after `./build.sh rootfs assemble`). Pages use the real
  Footstrap templates (`LUCI_THEME=bootstrap` for Bootstrap),
  `/cgi-bin/luci/admin/status/overview` is Status > Overview,
  `/cgi-bin/luci/login` is the login page (`?notice` shows the notice of a
  fork), and `package/*/htdocs` is served live, so edits need no rebuild.
* `tests/run.sh`: offline regression suite (about 20 s, no router): shell
  syntax, JSON, lint rules, the parsers against real captures, the stock
  dnsmasq wrapper, `/etc/config/rtk` quoting, the boot-env hook, every factory
  installer scenario, the banner, the theme defaults. Run it before every image.
* `tools/fwu-dryrun.sh`: runs the factory installer shipped in the image on a
  PC against stubbed stock tools through eleven upgrade situations (fresh
  install, reinstall, U-Boot env out of sync, corrupt upload, wrong device,
  oversized rootfs, unknown running bank, env not writable, other hardware
  revision, other revision's stock firmware, PHY IDs unreadable).
* `tools/probe.sh`: **read-only** script for the router (stock or NijikaWrt).
  It records the exact `diag`/`omcicli`/`flash`/`voipflashcmd` output formats,
  the layout NijikaWrt relies on and the hardware facts a device profile needs
  (switch PHY IDs, port status, kernel options). Secrets are redacted by default.
* `tools/omci-capture.sh`: OMCI baseline (every data-path ME class, the queue
  map, the connections) from a unit on live fibre, credentials masked.
* [docs/PORTING.md](PORTING.md): bringing up another hardware revision,
  and the list of pitfalls found on A1.
* [docs/RTKPON.md](RTKPON.md): the open OpenWrt target for the RTL9607DQ
  (`openwrt-rtkpon`, mainline kernel) compared with the A1 and B1, for a later
  stage without the stock kernel.
* `package/` is also an OpenWrt feed (Makefiles), so the packages can be built as
  `.apk` with the OpenWrt SDK.
