#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-only

# Native helpers, installed into the staged rootfs:
#   rtk-apply  /rtk/bin: runs in the stock chroot, compiled for the stock
#              userland (aarch64, glibc 2.30) against its libraries
#   logrelay   /usr/libexec/rtk: runs on the OpenWrt side, static (musl)
#   nbannounce /usr/libexec/nijika: LLDP and MNDP announcements, OpenWrt
#              side, static (musl)
#   nbdhcpd    /usr/libexec/nijika: DHCP server of LAN1 for PPPoE
#              Half-Bridge, OpenWrt side, static (musl)
#   nbdhcp6d   /usr/libexec/nijika: RA and DHCPv6 prefix delegation of
#              LAN1 for PPPoE Half-Bridge, OpenWrt side, static (musl)
#
#   scripts/build-helpers.sh <stage-root>     (called by assemble.sh)
#
# Compiler: zig cc (ZIG in build.conf), which can target an old glibc; a
# distribution cross gcc links against its own, newer glibc.
set -euo pipefail
. "$(dirname "$0")/lib.sh"

ROOT="${1:?usage: $0 <stage-root>}"
RTK="$ROOT/rtk"
SRC="$TOPDIR/package/rtk-vendor/src"
OUT="$BUILD_DIR/helpers"
mkdir -p "$OUT"

# rtk-apply: libmib calls of the stock boa form handlers. Libraries as
# linked by the stock wlan_apply, which calls into libmib the same way.
src="$SRC/rtk-apply.c"
bin="$OUT/rtk-apply"
if [ ! -x "$bin" ] || [ "$src" -nt "$bin" ] || [ "$0" -nt "$bin" ]; then
	log "compiling rtk-apply"
	# Same libraries as the stock wlan_apply: libmib leaves symbols of
	# librtk, libpthread and libcrypto (MD5_*) to the program. librtk.so has
	# no SONAME, so linked by path the build host's path would end up in
	# DT_NEEDED: link against a stub that carries SONAME librtk.so,
	# the stock one is loaded at run time. The rest are linked by path
	# (they have SONAMEs).
	link="$OUT/link"
	rm -rf "$link"; mkdir -p "$link"
	# librtk symbols rtk-apply calls itself must exist in the stub
	printf 'int rt_gpon_deactivate(void) { return 0; }\nint rt_gpon_activate(int s) { return s; }\n' > "$link/stub.c"
	$ZIG cc -target aarch64-linux-gnu.2.30 -shared -Wl,-soname,librtk.so \
		-o "$link/librtk.so" "$link/stub.c" || die "rtk-apply: stub failed (ZIG='$ZIG')"
	libs=""
	for l in libmib.so.0 libpthread.so.0 libssl.so.1.1 libcrypto.so.1.1 libcrypt.so.1 libm.so.6; do
		libs="$libs $RTK/lib/$l"
	done
	# shellcheck disable=SC2086
	$ZIG cc -target aarch64-linux-gnu.2.30 -Os -s -Wall -Werror \
		-o "$bin.tmp" "$src" \
		-Wl,--allow-shlib-undefined -Wl,--no-as-needed "$link/librtk.so" $libs \
		|| die "rtk-apply: compile failed (ZIG='$ZIG')"
	mv "$bin.tmp" "$bin"
fi
install -m 0755 "$bin" "$RTK/bin/rtk-apply"

# logrelay: stock syslog -> logd (see the source)
src="$SRC/logrelay.c"
bin="$OUT/logrelay"
if [ ! -x "$bin" ] || [ "$src" -nt "$bin" ] || [ "$0" -nt "$bin" ]; then
	log "compiling logrelay"
	# shellcheck disable=SC2086
	$ZIG cc -target aarch64-linux-musl -static -Os -s -Wall -Werror -o "$bin.tmp" "$src" \
		|| die "logrelay: compile failed (ZIG='$ZIG')"
	mv "$bin.tmp" "$bin"
fi
install -m 0755 "$bin" "$ROOT/usr/libexec/rtk/logrelay"

# nbannounce: LLDP and MNDP out of the LAN ports (see the source)
nsrc="$TOPDIR/package/nijika/src"
bin="$OUT/nbannounce"
if [ ! -x "$bin" ] || [ "$0" -nt "$bin" ] || [ -n "$(find "$nsrc" -newer "$bin" -print -quit)" ]; then
	log "compiling nbannounce"
	$ZIG cc -target aarch64-linux-musl -static -Os -s -Wall -Werror -I"$nsrc" -o "$bin.tmp" \
		"$nsrc/nbannounce.c" "$nsrc/announce.c" \
		|| die "nbannounce: compile failed (ZIG='$ZIG')"
	mv "$bin.tmp" "$bin"
fi
install -D -m 0755 "$bin" "$ROOT/usr/libexec/nijika/nbannounce"

# nbdhcpd: DHCP server of LAN1 for PPPoE Half-Bridge (see the source), with
# nbreconf.c (Reconfigure keys, HMAC-MD5) as nbdhcp6d
newer() { # <binary> <source...>: 0 when a source is newer than the binary
	local b=$1 f
	shift
	for f in "$@"; do [ "$f" -nt "$b" ] && return 0; done
	return 1
}
bin="$OUT/nbdhcpd"
if [ ! -x "$bin" ] || [ "$0" -nt "$bin" ] || newer "$bin" "$nsrc/nbdhcpd.c" "$nsrc/nbreconf.c" "$nsrc/nbreconf.h"; then
	log "compiling nbdhcpd"
	$ZIG cc -target aarch64-linux-musl -static -Os -s -Wall -Werror -I"$nsrc" -o "$bin.tmp" \
		"$nsrc/nbdhcpd.c" "$nsrc/nbreconf.c" \
		|| die "nbdhcpd: compile failed (ZIG='$ZIG')"
	mv "$bin.tmp" "$bin"
fi
install -D -m 0755 "$bin" "$ROOT/usr/libexec/nijika/nbdhcpd"

# nbdhcp6d: router advertisements and DHCPv6 prefix delegation of LAN1 for
# PPPoE Half-Bridge (see the source)
bin="$OUT/nbdhcp6d"
if [ ! -x "$bin" ] || [ "$0" -nt "$bin" ] || newer "$bin" "$nsrc/nbdhcp6d.c" "$nsrc/nbreconf.c" "$nsrc/nbreconf.h"; then
	log "compiling nbdhcp6d"
	$ZIG cc -target aarch64-linux-musl -static -Os -s -Wall -Werror -I"$nsrc" -o "$bin.tmp" \
		"$nsrc/nbdhcp6d.c" "$nsrc/nbreconf.c" \
		|| die "nbdhcp6d: compile failed (ZIG='$ZIG')"
	mv "$bin.tmp" "$bin"
fi
install -D -m 0755 "$bin" "$ROOT/usr/libexec/nijika/nbdhcp6d"
