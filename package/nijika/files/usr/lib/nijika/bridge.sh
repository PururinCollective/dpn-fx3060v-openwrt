# SPDX-License-Identifier: GPL-2.0-only

# shellcheck shell=ash
# Bridge Mode: the Device Role of Quick Setup (CLI: nijika role). Sourced
# after common.sh and apply.sh.
#
# The Internet connection PON_0 (ATM_VC_TBL record 0, the connection Quick
# Setup edits) becomes a bridged Ethernet connection bound to LAN1 only.
# The router on LAN1 connects to the ISP itself (PPPoE, DHCP, IPv6) on the
# VLAN of PON_0, untagged on the port. LAN2-LAN4 stay on the LAN of this
# device (its LAN address and DHCP server) for management, without
# Internet. The other WAN connections (VoIP, IPTV, TR-069) are not changed,
# except that LAN1 is removed from their port mapping.
#
# Changed for Bridge Mode, written back by the Router role:
#   PON_0      ChannelMode 0 (bridged), BridgeType 0 (Ethernet), NAPT 0,
#              DefaultGW 0, itfGroup LAN1, vlanTagGrp 0
#   other WAN  LAN1 removed from itfGroup
#   WiFi       both radios off (record 0 of WLAN_MBSSIB_TBL / WLAN1_MBSSIB_TBL)
#   LAN IPv6   RA server (V6_RADVD_ENABLE) and DHCPv6 server (DHCPV6_MODE)
#              off: the router on LAN1 announces its own prefix
# The values before the change are kept in nijika.bridge.router
# (KEY=VALUE, numeric values only) until the Router role restores them.
# A value changed by hand in Bridge Mode is replaced by the saved one.
#
# In Bridge Mode this device has no Internet connection of its own: Secure
# DNS, DDNS and WireGuard do not start (bridge_on in their init scripts).
#
#   bridge_enable / bridge_disable   write the configuration; the caller
#                                    commits (mib_commit) and reboots
#                                    (role_reboot). Return 1 with BR_ERR
#                                    on an error: the caller applies
#                                    BR_AREAS, no reboot.

BRIDGE_WAN=0
BRIDGE_PORT=1	# itfGroup bit of LAN1 (stock PMAP_*: LAN1..LAN4 = bits 0..3)

bridge_on() {
	[ "$(uci -q get nijika.bridge.enabled)" = 1 ]
}

# br_set KEY VALUE: write when the value differs. A WAN record is taken
# down with its old settings before its first write (apply_before), as the
# stock WAN form does. BR_SAVE=1: the old value goes to
# nijika.<BR_SEC>.router (BR_SEC: bridge, or halfbridge for PPPoE
# Half-Bridge, /usr/lib/nijika/halfbridge.sh). A key the stock
# configuration does not have (no second radio) is skipped.
br_set() {
	local cur n
	cur=$(mib_get "$1")
	[ -n "$cur" ] || return 0
	[ "$cur" = "$2" ] && return 0
	case "$1" in
		ATM_VC_TBL.*)
			n=${1#ATM_VC_TBL.}; n=${n%%.*}
			case " $BR_WAN " in
				*" $n "*) ;;
				*) BR_WAN="$BR_WAN $n"; apply_before "wan:$n" ;;
			esac ;;
	esac
	mib_set "$1" "$2" || { BR_ERR="flash set $1 failed"; return 1; }
	[ "$BR_SAVE" = 1 ] && uci add_list "nijika.${BR_SEC:-bridge}.router=$1=$cur"
	BR_KEYS="$BR_KEYS $1"
	return 0
}

br_done() {
	uci commit nijika
	BR_AREAS=$(printf '%s\n' $BR_KEYS | grep . | apply_areas)
}

# a write of bridge_enable failed: write the saved values back, so that
# nothing is left half in Bridge Mode
br_rollback() {
	local kv err="$BR_ERR" sec="${BR_SEC:-bridge}"
	BR_SAVE=0
	for kv in $(uci -q get "nijika.$sec.router"); do
		case "$kv" in *=*) br_set "${kv%%=*}" "${kv#*=}" ;; esac
	done
	if [ "$sec" = bridge ]; then
		uci -q delete nijika.bridge
	else
		uci -q delete "nijika.$sec.router"
		uci set "nijika.$sec.enabled=0"
	fi
	br_done
	BR_ERR="$err"
	return 1
}

bridge_enable() {
	local w="ATM_VC_TBL.$BRIDGE_WAN" i g
	BR_ERR="" BR_KEYS="" BR_WAN="" BR_AREAS="" BR_SEC=bridge
	bridge_on && return 0
	if [ "$(uci -q get nijika.halfbridge.enabled)" = 1 ]; then
		BR_ERR="PPPoE Half-Bridge is set: set the Router role first"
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
	uci -q delete nijika.bridge
	uci set nijika.bridge=bridge
	uci set nijika.bridge.enabled=0
	BR_SAVE=1
	br_set "$w.ChannelMode" 0 &&
	br_set "$w.BridgeType" 0 &&
	br_set "$w.NAPT" 0 &&
	br_set "$w.DefaultGW" 0 &&
	br_set "$w.itfGroup" "$BRIDGE_PORT" &&
	br_set "$w.vlanTagGrp" 0 || { br_rollback; return 1; }
	i=0
	while [ $i -lt 16 ] && [ -n "$(mib_get "ATM_VC_TBL.$i.ChannelMode")" ]; do
		if [ $i != $BRIDGE_WAN ]; then
			g=$(mib_get "ATM_VC_TBL.$i.itfGroup")
			case "$g" in ''|*[!0-9]*) g=0 ;; esac
			if [ $((g & BRIDGE_PORT)) -ne 0 ]; then
				br_set "ATM_VC_TBL.$i.itfGroup" $((g & ~BRIDGE_PORT)) || { br_rollback; return 1; }
			fi
		fi
		i=$((i + 1))
	done
	br_set WLAN_MBSSIB_TBL.0.wlanDisabled 1 &&
	br_set WLAN1_MBSSIB_TBL.0.wlanDisabled 1 &&
	br_set V6_RADVD_ENABLE 0 &&
	br_set DHCPV6_MODE 0 || { br_rollback; return 1; }
	uci set nijika.bridge.enabled=1
	br_done
	logger -t nijika "Device role: Bridge Mode (PON_0 bridged to LAN1)"
}

bridge_disable() {
	local kv
	BR_ERR="" BR_KEYS="" BR_WAN="" BR_AREAS="" BR_SAVE=0 BR_SEC=bridge
	bridge_on || return 0
	for kv in $(uci -q get nijika.bridge.router); do
		case "$kv" in *=*) ;; *) continue ;; esac
		br_set "${kv%%=*}" "${kv#*=}" || { br_done; return 1; }
	done
	uci set nijika.bridge.enabled=0
	uci -q delete nijika.bridge.router
	br_done
	logger -t nijika "Device role: Router (PON_0 settings restored)"
}

# role_reboot [SECONDS]: every change of the Device Role (Router, Bridge Mode,
# PPPoE Half-Bridge, Mesh Node) ends with a reboot: WAN, LAN ports, WiFi and
# the services start in the new role. The caller has committed the
# configuration. The delay lets the reply reach the browser or the terminal;
# vendor-shutdown releases the remaining WAN sessions.
role_reboot() {
	logger -t nijika "Device role changed: reboot"
	( sleep "${1:-2}"; reboot ) </dev/null >/dev/null 2>&1 &
}
