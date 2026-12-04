#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-only

# Build a patched stock D-Link firmware image with the upload signature check
# disabled, from the builder's own offline copy of the stock firmware.
#
# Usage: patch-stock-sig.sh <stock.bin> [output.bin]
#
# The stock DPN-FX3060V firmware V2.0.6 and later verifies an RSA-2048
# signature on the image uploaded through the web GUI before it runs the
# upgrade (observed: "Firmware signature verified failed, skip upgrading",
# GUI "Update firmware failed!(Invalid file)"). The check is in the web
# server "boa": the function that reads /etc/fwu_cert.pem and calls
# EVP_DigestVerifyFinal returns 0 on a valid signature and non-zero
# otherwise, and the upload handler refuses the image when it returns
# non-zero.
#
# This tool rewrites the first instructions of that function in the stock
# "boa" so that it returns 0 without reading the certificate or checking the
# signature. The patched firmware then accepts any uploaded image through the
# web GUI, which allows an upgrade from the patched firmware to NijikaWrt
# (the NijikaWrt factory image carries no D-Link signature).
#
# The patched image carries no valid RSA signature of its own. It installs
# from a stock firmware that does not verify the signature (V2.0.2 and
# earlier through the web GUI), or from the stock shell over SSH on a V2.0.6
# unit (tools/ssh-flash.py), which does not run the web server check.
#
# AGENTS.md section 1: the stock firmware and everything extracted from it
# stay offline and are never committed. This tool holds only the instruction
# pattern; it reads the stock image from the path given on the command line
# and writes the patched image to a path outside the tree.

set -euo pipefail

c_info=$'\033[1;36m'; c_warn=$'\033[1;33m'; c_err=$'\033[1;31m'; c_off=$'\033[0m'
[ -t 2 ] || { c_info=; c_warn=; c_err=; c_off=; }
log()  { printf '%s[sig-patch]%s %s\n' "$c_info" "$c_off" "$*" >&2; }
warn() { printf '%s[sig-patch]%s %s\n' "$c_warn" "$c_off" "$*" >&2; }
die()  { printf '%s[sig-patch]%s %s\n' "$c_err" "$c_off" "$*" >&2; exit 1; }
need() { local t; for t in "$@"; do command -v "$t" >/dev/null 2>&1 || die "missing host tool: $t"; done; }

[ $# -ge 1 ] && [ $# -le 2 ] || die "usage: ${0##*/} <stock.bin> [output.bin]"
SRC="$1"
[ -f "$SRC" ] || die "stock image not found: $SRC"
OUT="${2:-}"
if [ -z "$OUT" ]; then
	base="${SRC%.bin}"
	OUT="${base}_unlocked.bin"
fi

need tar md5sum unsquashfs mksquashfs python3

# --- work area ---------------------------------------------------------------
WORK="$(mktemp -d "${TMPDIR:-/tmp}/nijika-sigpatch.XXXXXX")"
cleanup() { rm -rf "$WORK"; }
trap cleanup EXIT

log "stock image: $SRC ($(wc -c < "$SRC") bytes)"
mkdir -p "$WORK/img"

# The stock image is a tar (fwu.sh dtb rootfs kimage fwu_ver hw_ver md5.txt),
# padded to 512-byte blocks, with a 256-byte RSA-2048 signature appended on
# the signed releases. tar reads the members and ignores the trailer.
tar -xf "$SRC" -C "$WORK/img" 2>/dev/null || die "not a stock D-Link firmware tar: $SRC"
for m in fwu.sh dtb rootfs kimage fwu_ver hw_ver md5.txt; do
	[ -f "$WORK/img/$m" ] || die "'$m' missing in $SRC (not a stock DPN-FX3060V firmware?)"
done

ver="$(head -n 1 "$WORK/img/fwu_ver" 2>/dev/null || true)"
log "stock version: ${ver:-unknown}"
# The signature check is in V2.0.6 and later. The tool patches any version
# whose boa carries the function, and warns on an unexpected version string.
case "$ver" in
	DPN-FX3060V_V2.*) : ;;
	*) warn "unexpected version '$ver' (this tool targets DPN-FX3060V V2.x)" ;;
esac

[ "$(head -c 4 "$WORK/img/rootfs")" = "hsqs" ] || die "stock rootfs is not squashfs"

# --- unpack the rootfs -------------------------------------------------------
log "unpacking the stock rootfs"
RF="$WORK/rootfs"
# unsquashfs returns a non-zero status when it cannot set ownership as a
# non-root user (every stock file is owned by root), although it extracts the
# files. Check for the expected file instead of the exit status.
unsquashfs -d "$RF" -n "$WORK/img/rootfs" >/dev/null 2>&1 || true
BOA="$RF/bin/boa"
[ -f "$BOA" ] || die "bin/boa not found in the stock rootfs (unsquashfs failed)"

# --- patch the signature check in boa ----------------------------------------
# The verify function begins with the prologue
#   stp x29, x30, [sp, #-0x170]!   fd 7b a9 a9   (frame set-up)
#   mov x29, sp                    fd 03 00 91
#   str x0,  [sp, #0x18]           e0 0f 00 f9   (image path argument)
#   str x1,  [sp, #0x10]           e1 0b 00 f9   (image size argument)
# The first twelve bytes are unique in the stock boa. The patch replaces the
# first two instructions with
#   mov w0, #0                     00 00 80 52   (return value 0 = signature OK)
#   ret                            c0 03 5f d6
# so the function returns at once. The link register (x30) is untouched
# because no frame is set up, and the rest of the function stays in place as
# dead code.
log "patching the signature check in bin/boa"
python3 -I - "$BOA" <<'PY' || die "boa: could not disable the signature check (see above)"
import sys
p = sys.argv[1]
d = bytearray(open(p, 'rb').read())

anchor = bytes.fromhex('fd7ba9a9fd030091e00f00f9')   # stp;mov x29,sp;str x0
patched = bytes([0x00, 0x00, 0x80, 0x52,             # mov w0, #0
                 0xc0, 0x03, 0x5f, 0xd6])            # ret

i = d.find(anchor)
if i == -1:
    # Already patched? The replacement begins with the mov/ret pair.
    if d.find(patched) != -1 and d.find(anchor) == -1:
        sys.exit('boa: signature check not found and a mov/ret is present; refusing to guess')
    sys.exit('boa: signature verify function not found (different stock firmware?)')
if d.find(anchor, i + 1) != -1:
    sys.exit('boa: signature verify function prologue is not unique')

d[i:i+8] = patched
open(p, 'wb').write(d)
print('boa: rtk_fwu_verify_fw now returns 0 at file offset 0x%x' % i, file=sys.stderr)
PY

# Sanity: the error string of the check stays in the binary (the body is kept
# as dead code), and the patched bytes are in place.
grep -q "Firmware signature verified failed" "$BOA" ||
	warn "boa: the expected signature string is absent after patching"

# --- repack the rootfs -------------------------------------------------------
# Match the stock superblock: SQUASHFS 4.0, xz, 128 KiB blocks, all files
# owned by root, fragments always used. The repacked rootfs is about the same
# size as the stock one and fits the target ubi_r volume.
log "repacking the rootfs (squashfs xz, 128 KiB blocks)"
NEWRF="$WORK/rootfs.new"
mksquashfs "$RF" "$NEWRF" -comp xz -b 131072 -always-use-fragments -all-root \
	-noappend -no-progress >/dev/null 2>&1 || die "mksquashfs failed"
[ "$(head -c 4 "$NEWRF")" = "hsqs" ] || die "repacked rootfs is not squashfs"
mv "$NEWRF" "$WORK/img/rootfs"
log "rootfs: $(wc -c < "$WORK/img/rootfs") bytes"

# --- regenerate md5.txt ------------------------------------------------------
# The stock fwu.sh checks dtb, kimage and rootfs against md5.txt, and
# fwu_starter.sh checks fwu.sh. Keep the stock member order.
log "regenerating md5.txt"
( cd "$WORK/img" && md5sum dtb rootfs kimage fwu_ver hw_ver fwu.sh > md5.txt )

# --- repack the firmware tar -------------------------------------------------
# Same member order as the stock image. The result carries no RSA signature
# trailer: it is an unsigned image, for the web GUI of a stock firmware that
# does not verify the signature, or for the stock shell (tools/ssh-flash.py).
log "packing the patched firmware"
tar --format=gnu --owner=0 --group=0 --numeric-owner \
	-C "$WORK/img" -cf "$OUT" fwu.sh dtb rootfs kimage fwu_ver hw_ver md5.txt

log "patched firmware: $OUT ($(wc -c < "$OUT") bytes)"
log "signature check disabled. Install it from a stock firmware that does not"
log "verify the signature (web GUI of V2.0.2 and earlier), or over SSH with"
log "tools/ssh-flash.py on a V2.0.6 unit."
