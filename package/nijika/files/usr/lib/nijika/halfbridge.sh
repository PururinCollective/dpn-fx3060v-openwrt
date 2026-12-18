# SPDX-License-Identifier: GPL-2.0-only

# shellcheck shell=ash
# PPPoE Half-Bridge: a Device Role of Quick Setup (CLI: nijika role
# halfbridge, nijika halfbridge). Sourced after common.sh, apply.sh and
# bridge.sh.
#
# This device keeps the PPPoE session of the Internet connection PON_0,
# with the hardware acceleration of the stock stack, and gives the PPPoE
# address to the router on LAN1 by DHCP, as a /32 address with the gateway
# 198.51.100.1 (RFC 5737). With a routed subnet (nijika.halfbridge.subnet, the
# ISP routes it to the PPPoE connection), every address of the subnet is
# given out as well: several routers on a switch at LAN1 share the
# connection. LAN2-LAN4 stay on the LAN of this device for management,
# without Internet. 198.51.100.1 is the management address on LAN1.
#
# Changed for PPPoE Half-Bridge, written back by the Router role:
#   PON_0      NAPT 0: no NAT, the address belongs to the router on LAN1
#   other WAN  LAN1 removed from itfGroup
#   WiFi       both radios off (record 0 of WLAN_MBSSIB_TBL / WLAN1_MBSSIB_TBL)
#   LAN IPv6   RA server (V6_RADVD_ENABLE) and DHCPv6 server (DHCPV6_MODE) off
# The values before the change are kept in nijika.halfbridge.router
# (KEY=VALUE, numeric values only) until the Router role restores them.
#
# The running part is /usr/libexec/nijika/halfbridge (service
# nijika-halfbridge): the addresses, LAN1, the DHCP server of LAN1
# (nbdhcpd) and the firewall rules follow the PPPoE session.
#
# Settings (uci nijika.halfbridge):
#   enabled     1: PPPoE Half-Bridge role
#   subnet      routed subnet A.B.C.D/N (N 24-30), empty: the PPPoE address only
#   lease_time  DHCP lease time in seconds: 300 (default), 600, 1800, 3600
#   dns         DNS servers for LAN1 (list, IPv4 and IPv6); empty: the DNS
#               servers of the PPPoE connection and of its DHCPv6 lease
#   ipv6        1 (default): the delegated IPv6 prefix of the PPPoE
#               connection to the routers on LAN1 (router advertisements,
#               DHCPv6 prefix delegation); 0: no IPv6 on LAN1
#   reconfigure 1: a new PPPoE address or IPv6 prefix goes to the routers by
#               DHCPv4 FORCERENEW (RFC 3203, nonce of RFC 6704) and DHCPv6
#               Reconfigure (RFC 8415), both signed with HMAC-MD5, as
#               use-reconfigure=yes on a DHCP server of RouterOS; LAN1 stays
#               on, also while PPPoE is down. For routers that accept them
#               (allow-reconfigure=yes on RouterOS). 0 (default): LAN1 off
#               while PPPoE is down
#
#   halfbridge_enable / halfbridge_disable   write the configuration; the
#                                    caller commits (mib_commit) and reboots
#                                    (role_reboot, bridge.sh). Return 1 with
#                                    BR_ERR on an error: the caller applies
#                                    BR_AREAS, no reboot.

HB_WAN=0
HB_PORT=1		# itfGroup bit of LAN1 (stock PMAP_*: LAN1..LAN4 = bits 0..3)
HB_SWPORT=0		# switch port of LAN1 (rt_port), as rtk-apply lan-port
HB_ADDR=198.51.100.1	# gateway and management address on LAN1
HB_DIR=/tmp/nijika/halfbridge
HB_LEASE_TIMES="300 600 1800 3600"

hb_on() {
	[ "$(uci -q get nijika.halfbridge.enabled)" = 1 ]
}

# hb_section: the section with enabled set. The LuCI menu shows Network >
# Wireless, Port Forwarding and the other pages of the Router role only while
# nijika.halfbridge.enabled is 0 (menu.d depends): a missing option hides
# them. The caller commits.
hb_section() {
	[ -n "$(uci -q get nijika.halfbridge.enabled)" ] && return 0
	uci set nijika.halfbridge=halfbridge
	uci set nijika.halfbridge.enabled=0
}

hb_ipv6_on() {
	[ "$(uci -q get nijika.halfbridge.ipv6)" != 0 ]
}

hb_reconf_on() {
	[ "$(uci -q get nijika.halfbridge.reconfigure)" = 1 ]
}

# hb_lease_time -> the configured lease time, 300 when not one of the choices
hb_lease_time() {
	local t
	t=$(uci -q get nijika.halfbridge.lease_time)
	case " $HB_LEASE_TIMES " in
		*" $t "*) echo "$t" ;;
		*) echo 300 ;;
	esac
}

# --- addresses ---------------------------------------------------------------

# hb_ip2int A.B.C.D -> integer; return 1 when not a dotted quad
hb_ip2int() {
	local a b c d x
	case "$1" in
		*[!0-9.]*|*..*|.*|*.) return 1 ;;
		*.*.*.*.*) return 1 ;;
		*.*.*.*) ;;
		*) return 1 ;;
	esac
	x=$1
	a=${x%%.*}; x=${x#*.}
	b=${x%%.*}; x=${x#*.}
	c=${x%%.*}; d=${x#*.}
	for x in "$a" "$b" "$c" "$d"; do
		case "$x" in ''|0?*) [ "$x" = 0 ] || return 1 ;; esac
		[ "$x" -le 255 ] || return 1
	done
	echo $(( (a << 24) | (b << 16) | (c << 8) | d ))
}

hb_int2ip() {
	echo "$(( ($1 >> 24) & 255 )).$(( ($1 >> 16) & 255 )).$(( ($1 >> 8) & 255 )).$(( $1 & 255 ))"
}

# hb_subnet_check A.B.C.D/N: 0 when the routed subnet can be used, else 1
# with the reason in HB_SUBNET_ERR. HB_SUBNET_WARN: a private or shared
# address range (only a warning, an ISP can route any range).
#   - prefix length 24-30 (/31 and /32 are not a subnet)
#   - A.B.C.D is the network address (123.0.0.4/30 yes, 123.0.0.4/29 no)
#   - not the LAN subnet of this device (LAN_IP_ADDR / LAN_SUBNET)
hb_subnet_check() {
	local ip=${1%/*} n=${1#*/} v mask lan lm lv
	HB_SUBNET_ERR="" HB_SUBNET_WARN=""
	if [ "$ip" = "$1" ] || ! v=$(hb_ip2int "$ip"); then
		HB_SUBNET_ERR="Subnet $1 is not in the form A.B.C.D/N"
		return 1
	fi
	case "$n" in
		2[4-9]|30) ;;
		*) HB_SUBNET_ERR="Subnet $1: the prefix length must be 24-30"; return 1 ;;
	esac
	mask=$(( (0xffffffff << (32 - n)) & 0xffffffff ))
	if [ $((v & mask)) -ne "$v" ]; then
		HB_SUBNET_ERR="Subnet $1 is not aligned: the network address of /$n is $(hb_int2ip $((v & mask)))"
		return 1
	fi
	lan=$(mib_get LAN_IP_ADDR)
	lm=$(mib_get LAN_SUBNET)
	if lv=$(hb_ip2int "$lan") && lm=$(hb_ip2int "${lm:-255.255.255.0}"); then
		# overlap: the two networks are equal under the shorter of the
		# two masks
		[ "$mask" -lt "$lm" ] && lm=$mask
		if [ $((v & lm)) -eq $((lv & lm)) ]; then
			HB_SUBNET_ERR="Subnet $1 overlaps the LAN of this device ($lan)"
			return 1
		fi
	fi
	case "$ip" in
		10.*|192.168.*|172.1[6-9].*|172.2[0-9].*|172.3[01].*|100.6[4-9].*|100.[7-9][0-9].*|100.1[01][0-9].*|100.12[0-7].*)
			HB_SUBNET_WARN="Subnet $1 is a private or shared address range" ;;
	esac
	return 0
}

# hb_subnet_get: HB_SUBNET = the routed subnet when it can be used, else
# empty (the PPPoE address only); HB_SUBNET_ERR says why a set subnet is
# not used, HB_SUBNET_WARN as hb_subnet_check
hb_subnet_get() {
	local s
	HB_SUBNET="" HB_SUBNET_ERR="" HB_SUBNET_WARN=""
	s=$(uci -q get nijika.halfbridge.subnet)
	[ -n "$s" ] || return 0
	hb_subnet_check "$s" && HB_SUBNET=$s
	return 0
}

# hb_pool PPPOE_ADDRESS [SUBNET] -> the addresses for LAN1, one per line:
# the PPPoE address first, then every address of the subnet (network and
# broadcast address included: each router gets a /32), the PPPoE address
# not twice
hb_pool() {
	local ip=${2%/*} n=${2#*/} v last
	echo "$1"
	[ -n "$2" ] || return 0
	v=$(hb_ip2int "$ip") || return 0
	last=$(( v + (1 << (32 - n)) - 1 ))
	while [ "$v" -le "$last" ]; do
		ip=$(hb_int2ip "$v")
		[ "$ip" = "$1" ] || echo "$ip"
		v=$((v + 1))
	done
}

# --- configuration (Device Role) ---------------------------------------------

halfbridge_enable() {
	local w="ATM_VC_TBL.$HB_WAN" i g
	BR_ERR="" BR_KEYS="" BR_WAN="" BR_AREAS="" BR_SEC=halfbridge
	hb_on && return 0
	if bridge_on; then
		BR_ERR="Bridge Mode is set: set the Router role first"
		return 1
	fi
	if [ "$(mib_get MAP_CONTROLLER)" = 2 ]; then
		BR_ERR="the EasyMesh agent role (Mesh Node) is set: set the Router role first"
		return 1
	fi
	if [ -z "$(mib_get "$w.ChannelMode")" ]; then
		BR_ERR="no WAN connection PON_0"
		return 1
	fi
	if [ "$(mib_get "$w.ChannelMode")" != 2 ]; then
		BR_ERR="PON_0 is not a PPPoE connection"
		return 1
	fi
	uci set nijika.halfbridge=halfbridge
	uci -q delete nijika.halfbridge.router
	uci set nijika.halfbridge.enabled=0
	BR_SAVE=1
	br_set "$w.NAPT" 0 || { br_rollback; return 1; }
	i=0
	while [ $i -lt 16 ] && [ -n "$(mib_get "ATM_VC_TBL.$i.ChannelMode")" ]; do
		if [ $i != $HB_WAN ]; then
			g=$(mib_get "ATM_VC_TBL.$i.itfGroup")
			case "$g" in ''|*[!0-9]*) g=0 ;; esac
			if [ $((g & HB_PORT)) -ne 0 ]; then
				br_set "ATM_VC_TBL.$i.itfGroup" $((g & ~HB_PORT)) || { br_rollback; return 1; }
			fi
		fi
		i=$((i + 1))
	done
	br_set WLAN_MBSSIB_TBL.0.wlanDisabled 1 &&
	br_set WLAN1_MBSSIB_TBL.0.wlanDisabled 1 &&
	br_set V6_RADVD_ENABLE 0 &&
	br_set DHCPV6_MODE 0 || { br_rollback; return 1; }
	uci set nijika.halfbridge.enabled=1
	br_done
	logger -t nijika "Device role: PPPoE Half-Bridge (PPPoE address of PON_0 to LAN1)"
}

halfbridge_disable() {
	local kv
	BR_ERR="" BR_KEYS="" BR_WAN="" BR_AREAS="" BR_SAVE=0 BR_SEC=halfbridge
	hb_on || return 0
	for kv in $(uci -q get nijika.halfbridge.router); do
		case "$kv" in *=*) ;; *) continue ;; esac
		br_set "${kv%%=*}" "${kv#*=}" || { br_done; return 1; }
	done
	uci set nijika.halfbridge.enabled=0
	uci -q delete nijika.halfbridge.router
	br_done
	logger -t nijika "Device role: Router (PON_0 settings restored)"
}
