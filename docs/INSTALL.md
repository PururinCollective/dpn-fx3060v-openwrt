# Installation

This page describes how to install and update NijikaWrt, the first boot, the
first install on the B1 from the stock shell and the patched stock V2.0.6.
Read [Recovery](RECOVERY.md) before the first flash.

## Flashing

Either image always goes to the **inactive** bank; the running firmware is
never overwritten.

* **First install, from stock firmware: `-factory.bin`.** A1: use *Management >
  Upgrade Firmware* in the D-Link web GUI. The stock `boa` runs the NijikaWrt `fwu.sh`,
  which checks md5 and writes `ubi_{DTB,k,r}<n>`. The stock GUI rejects the
  sysupgrade image because it has no `fwu.sh`. B1: the web GUI of stock
  V2.0.6 and later accepts only images signed by D-Link, so the first install
  runs `fwu.sh` from the stock shell on the serial console
  ([B1 install](#b1-first-install-from-the-stock-shell)).
* **Keeping stock + NijikaWrt side by side (recommended): update from the stock
  bank with `-factory.bin`.** There are only two banks. Boot the stock bank
  (`nijika boot <stock bank>`), then upload the new `-factory.bin` in the stock
  GUI (A1) or install it from the stock shell (B1). It replaces the old
  NijikaWrt in the other bank, and OpenWrt settings start fresh.
* **Updates from NijikaWrt: `-sysupgrade.bin`** (sysupgrade, LuCI *System >
  Backup / Flash Firmware* or *Nijika > Firmware Banks*, `nijika upgrade`) always
  write the **other** bank. If that bank holds the stock D-Link firmware, they
  **refuse**, so stock is never lost by accident. Override with `sysupgrade -F`,
  `nijika upgrade --replace-stock`, or the confirmation tick box in LuCI. With
  NijikaWrt in both banks this is a normal A/B update. sysupgrade checks the
  board (`dlink,dpn-fx3060v-a1`) and the image CRC from the fwtool metadata. The
  new bank is tried once (60 s U-Boot watchdog) and committed after a good boot;
  OpenWrt settings are kept unless `-n` is given. A rootfs volume of the other
  bank that is too small for the image (some units ship 25 MiB `ubi_r0` /
  `ubi_r1`) is grown to 70 MiB first, when enough UBI erase blocks are free,
  as the factory installer does.
* **One bank keeps the stock firmware**: at least V1.1.2 on the A1 (V2.0.6 on
  the B1). NijikaWrt in both banks, or an older stock bank, is `[FAIL]` in
  `nijika boot`: write the stock firmware back to one bank. This is a
  condition for test reports, issues and pull requests (AGENTS.md section 10).
* **Back to stock:** `nijika boot <bank>` if a bank still has D-Link firmware.
  The D-Link `.bin` can also be flashed through *Nijika > Firmware Banks* or
  `nijika upgrade`. With `sysupgrade`/LuCI *Flash Firmware* it must be forced
  (`sysupgrade -F -n DPN-FX3060V_<version>.bin`, or the "Force" checkbox), because a
  stock image carries no board metadata.

## First boot

* The UBI volume `rootfs_data` is created from free space (about 30 MiB) for the
  OpenWrt overlay. A factory flash from the stock GUI resets it, so every
  factory install starts with OpenWrt defaults; sysupgrade keeps settings.
* LuCI: `http://192.168.0.1/` (the LAN IP from the stock config). Same as
  stock OpenWrt: user `root` with **no password**. LuCI shows "No password
  set!"; set one under *System > Administration* (or `passwd` on the shell).
  The stock D-Link accounts (`tmadmin` and others) only apply to the stock GUI on port
  8080 and HTTPS 443 (router-only by default; `nijika boa lan` opens it to the LAN).
* SSH: `ssh root@192.168.0.1`. Serial console (ttyS0): press Enter for a root
  shell; no login, like OpenWrt (`system.@system[0].ttylogin=0`).

## B1 first install from the stock shell

The web GUI of stock V2.0.6 and later (the B1 minimum, V2.0.7 is the retail
firmware) checks an RSA-2048 signature of D-Link's on the uploaded image and
rejects any other image before it runs `fwu.sh` (UART: `Firmware signature
verified failed, skip upgrading`). The first install on a B1 therefore runs
the same `fwu.sh` from the stock shell. The installer makes the same checks
as on the web path (stock minimum, switch PHY IDs, running bank, md5, volume
sizes) and grows the 25 MiB `ubi_r` of the target bank (devices/dpn-fx3060v-b1/NOTES.md).

### Updater for the original stock V2.0.6

When the stock shell is hard to reach over the serial console, telnet or
SSH, use [dpn-fx3060v-updater](https://github.com/PururinCollective/dpn-fx3060v-updater) (RTL960x NIJIKA Firmware Updater) on a
PC on the LAN of the router. It is the GUI port of `tools/ssh-flash.py`:
it enables SSH through the stock web GUI when SSH does not answer, logs in
with the stock account `tmadmin` (default password from the MAC address,
see below), has the router fetch the image over HTTP, runs `fwu.sh` for the
inactive bank, sets the trial boot and reboots. It installs the NijikaWrt
B1 `-factory.bin` and the patched V2.0.6 of `tools/patch-stock-sig.sh`.

Requirements: Windows with .NET Framework 4.8.1 or Linux with Mono, the PC
firewall open for inbound TCP from the router, the router running the stock
firmware. Keep a serial console log for every install when one is
available. The tool is experimental.

### Install from the stock shell

Requirements: the serial console (ttyS0, 115200 8N1, keep a log), the stock
console login, a PC on the LAN (for example 192.168.0.2) with a TFTP server
that serves the B1 `-factory.bin`.

1. Log in on the stock console. At the D-Link CLI prompt `>`, enter `sh` for
   the shell. The stock console logs out after an idle time; log in again
   when the `login:` prompt is back.
2. Find the running bank: `root=31:8` in `/proc/cmdline` is bank 0,
   `root=31:11` is bank 1. The target bank is the other one.
3. Copy the image to `/tmp`. The stock `tftp` client is interactive:

   ```
   cd /tmp
   tftp 192.168.0.2 69
   tftp> binary
   tftp> get NijikaWrt-r<N>-25.12.5-dlink_dpn-fx3060v-b1-factory.bin /tmp/img.tar
   tftp> quit
   md5sum /tmp/img.tar
   ```

   Compare the md5 with the md5 of the file on the PC.
4. Run the installer for the target bank (here bank 0):

   ```
   tar xf /tmp/img.tar fwu.sh
   sh fwu.sh 0 /tmp/img.tar
   ```

   It ends with `[+] Successfully updated image 0!!`. A failure before
   `[~] writing ...` means nothing was written (docs/RECOVERY.md).
5. Set the trial boot and the commit, then reboot:

   ```
   nv setenv sw_tryactive 0
   nv setenv sw_updater nijika
   reboot
   ```

   U-Boot boots bank 0 once with the 60 s watchdog. After a good boot the
   stock `fw_loaded.sh` commits bank 0 because `sw_updater` is set. Without
   it, bank 0 is not committed and the next reboot returns to the stock bank.
6. Check on NijikaWrt: `nijika boot` shows `sw_commit : 0`, `sw_tryactive :
   2` and `[ OK ] bank 1: stock firmware DPN-FX3060V_V2.0.x`. `/overlay` is
   mounted (`grep overlay /proc/mounts`).

Later updates use `-sysupgrade.bin` from NijikaWrt (sysupgrade, LuCI,
`nijika upgrade`), which never go through the stock web GUI.

## Patched V2.0.6: unlock the stock web GUI

The signature check of stock V2.0.6 is in the web server `boa`: the function
that reads `/etc/fwu_cert.pem` and runs `EVP_DigestVerifyFinal` returns 0 on a
valid signature, and the upload handler refuses the image when it returns
non-zero. [`tools/patch-stock-sig.sh`](../tools/patch-stock-sig.sh) rewrites the
first instructions of that function to return 0 on the builder's own offline
copy of the stock firmware, so the patched V2.0.6 accepts any uploaded image
through the web GUI. From the patched V2.0.6, the first install of NijikaWrt
then runs from the stock GUI as on the A1, with no serial console. The other
bank keeps the signed stock V2.0.6 (the B1 minimum, AGENTS.md section 10).

D-Link's firmware is not redistributable and is never committed. The tool
reads the stock `.bin` and writes the patched image outside the tree:

```bash
tools/patch-stock-sig.sh DPN-FX3060V_V2.0.6_<date>.bin DPN-FX3060V_V2.0.6_unlocked.bin
```

The patched image carries no valid D-Link signature of its own, so it installs
one of two ways:

* **From stock V2.0.2 or earlier**, which does not verify the signature: the
  stock web GUI accepts it (*Management -> Upgrade Firmware*). A V2.0.2 stock
  bank is below the B1 minimum, so the patched V2.0.6 raises the stock bank to
  the minimum at the same time.
* **From stock V2.0.6**, whose web GUI rejects it: over SSH with
  [`tools/ssh-flash.py`](../tools/ssh-flash.py) or its GUI port
  [dpn-fx3060v-updater](https://github.com/PururinCollective/dpn-fx3060v-updater), which run the same `fwu.sh` from the stock
  shell and do not reach the web server check.

```bash
python3 tools/ssh-flash.py --image DPN-FX3060V_V2.0.6_unlocked.bin
```

The updater logs in as the stock account `tmadmin` with the default password
`Adm@XXXX`, where `XXXX` is the last four hexadecimal digits of the router's
MAC address in upper case, read from the local ARP table (`arp -a`). For a
router at `40:86:cb:76:7e:45` the password is `Adm@7E45`. When the `tmadmin`
login fails, the stock password has been changed: the updater reports this and
asks for the password. The default address is `192.168.0.1`; `--host`,
`--user`, `--password` and `--bank` override it. The image always goes to the
inactive bank. The same tool installs the NijikaWrt `-factory.bin` directly
over SSH.

Secure Shell (SSH) must be enabled on the router. When it does not answer, the
updater enables it through the stock web GUI by itself: it logs in with the
same user name and password, posts the Remote Access form with the *Secure
Shell(SSH)* LAN box ticked for IPv4 and IPv6, and retries the SSH login.
The web GUI account can differ from the SSH account: pass `--web-user` and
`--web-password` when it does (they default to `--user` and the SSH password).
`--ssh-wan` also opens SSH on the WAN (LAN only by default); `--no-web-enable`
skips the web GUI step, for a unit where SSH is enabled by hand (stock GUI
*Advance -> Remote Access -> Secure Shell(SSH)*, tick the LAN box for IPv4 and
IPv6, *Apply Changes*). `tools/ssh-flash.py` needs `paramiko` 3.x
(`pip install 'paramiko<4'`): paramiko 4 and later dropped the ssh-rsa host
key the stock dropbear presents and cannot connect to it. The web GUI step
uses the Python standard library only, and the router needs `curl`, which the
stock firmware has.

The SSH install over `tools/ssh-flash.py` is verified on a B1 unit: the
patched V2.0.6 was written to the inactive bank and committed on a good boot
(2026-12-05). The web GUI SSH-enable step and the install from the patched
web GUI are not yet verified on hardware (AGENTS.md section 11). The tools
remain experimental.
