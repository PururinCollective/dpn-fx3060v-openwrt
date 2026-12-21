# SPDX-License-Identifier: GPL-2.0-only

# shellcheck shell=ash
# PPPoE Re-dial: the settings (LuCI: Network > PPPoE Re-dial, CLI: nijika
# redial). Sourced after common.sh and halfbridge.sh (hb_ip2int, hb_int2ip,
# HB_*). The running part is /usr/libexec/nijika/redial (service
# nijika-redial).
#
# Settings (uci nijika.redial):
#   enabled    1: re-dial PON_0 until the PPPoE address is in a wanted prefix;
#              0 (default): off
#   prefix     wanted IPv4 prefixes A.B.C.D/N (list, N 8-32). None valid: no
#              re-dial
#   max_tries  re-dials in a row, 1-100 (default 15); then the last address
#              stays until the PPPoE session ends by itself
#   delay      seconds between the end of the session and the next dial,
#              3-300 (default 5)

RD_DIR=/tmp/nijika/redial

# rd_prefix A.B.C.D/N -> the prefix with its network address
# (175.140.12.14/13 -> 175.136.0.0/13); return 1 when it is not valid
rd_prefix() {
	local ip=${1%/*} n=${1##*/} v
	[ "$ip" != "$1" ] && v=$(hb_ip2int "$ip") || return 1
	case "$n" in [89]|[12][0-9]|3[0-2]) ;; *) return 1 ;; esac
	echo "$(hb_int2ip $(( v & (0xffffffff << (32 - n)) & 0xffffffff )))/$n"
}

# rd_match ADDRESS PREFIX... -> the first prefix that contains the address
rd_match() {
	local a p v n
	a=$(hb_ip2int "$1") || return 1
	shift
	for p in "$@"; do
		n=${p##*/}
		v=$(hb_ip2int "${p%/*}") || continue
		[ $(( (a ^ v) >> (32 - n) )) = 0 ] && { echo "$p"; return 0; }
	done
	return 1
}

rd_num() { # value min max default
	case "$1" in ''|*[!0-9]*|0?*|????*) echo "$4"; return ;; esac
	if [ "$1" -ge "$2" ] && [ "$1" -le "$3" ]; then echo "$1"; else echo "$4"; fi
}

# RD_PREFIXES (valid, network addresses), RD_INVALID, RD_MAX, RD_DELAY
rd_load() {
	local p q
	RD_PREFIXES="" RD_INVALID=""
	for p in $(uci -q get nijika.redial.prefix); do
		if q=$(rd_prefix "$p"); then
			RD_PREFIXES="${RD_PREFIXES:+$RD_PREFIXES }$q"
		else
			RD_INVALID="${RD_INVALID:+$RD_INVALID }$p"
		fi
	done
	RD_MAX=$(rd_num "$(uci -q get nijika.redial.max_tries)" 1 100 15)
	RD_DELAY=$(rd_num "$(uci -q get nijika.redial.delay)" 3 300 5)
}

rd_on() {
	[ "$(uci -q get nijika.redial.enabled)" = 1 ]
}

# rd_role -> why the service does not run in this device role (bridge, mesh);
# empty when it does (Router, PPPoE Half-Bridge)
rd_role() {
	if [ "$(uci -q get nijika.bridge.enabled)" = 1 ]; then
		echo bridge
	elif [ "$(uci -q get nijika.vendor.easymesh)" = agent ]; then
		echo mesh
	fi
}

# rd_pid -> the process id of the running service
rd_pid() {
	local pid
	read -r pid 2>/dev/null < "$RD_DIR/pid" || return 1
	case "$pid" in ''|*[!0-9]*) return 1 ;; esac
	grep -q redial "/proc/$pid/cmdline" 2>/dev/null && echo "$pid"
}

# rd_hold ADDRESS: 0 while PPPoE Re-dial is not finished with this PPPoE
# address. PPPoE Half-Bridge gives an address to LAN1 only after that: it is in
# a wanted prefix, or the re-dials are used up. Off, no prefix or no PPPoE: no
# wait. Without a running service (start, respawn) the caller limits the wait.
rd_hold() {
	local st ip
	rd_on && [ -z "$(rd_role)" ] || return 1
	st=$(sed -n 's/^ST=//p' "$RD_DIR/state" 2>/dev/null)
	ip=$(sed -n 's/^IP=//p' "$RD_DIR/state" 2>/dev/null)
	case "$st" in
		noprefix|nopppoe) return 1 ;;
		matched|kept) [ "$ip" != "$1" ] ;;
		*) return 0 ;;
	esac
}
