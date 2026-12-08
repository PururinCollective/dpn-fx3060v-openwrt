# SPDX-License-Identifier: GPL-2.0-only

# shellcheck shell=ash
# A/B firmware handling for the DPN-FX3060V. Requires common.sh.
#
# Two image formats are accepted:
#
#  factory     stock D-Link tar (also what the stock web GUI flashes):
#                fwu.sh dtb kimage rootfs fwu_ver hw_ver md5.txt
#              integrity: md5.txt
#  sysupgrade  OpenWrt NAND sysupgrade tar + fwtool metadata trailer:
#                sysupgrade-<board>/{CONTROL,kernel,root,dtb}
#              integrity: fwtool trailer CRC, board: metadata supported_devices
#
# Each image carries the stock kernel + device tree of one hardware revision.
# NijikaWrt images name it (sysupgrade metadata "nijika.phy_ids", or the
# IMG_PHY_IDS line of the factory fwu.sh) and must match the switch PHY IDs of
# this unit; a stock D-Link image must match this revision's stock version.
# `touch /tmp/nijika_force` overrides (sysupgrade -F skips the check too).
#
# dtb/kernel/rootfs are written to ubi_DTB<n>/ubi_k<n>/ubi_r<n> of the bank
# we are NOT running from. U-Boot then boots it once (sw_tryactive) with a
# 60 s watchdog; the stock fw_loaded.sh commits it after a good boot.

FW_BOARD=$(echo "$NIJIKA_BOARD" | tr ',' '_')
FW_META=/tmp/.nijika-fw-meta.json
FW_FORCE_FILE=/tmp/nijika_force

# fw_detect IMAGE -> sets FW_FMT, FW_DTB, FW_KERNEL, FW_ROOT (tar member names)
fw_detect() {
	local list other
	FW_FMT=""
	list=$(tar -tf "$1" 2>/dev/null)
	if echo "$list" | grep -qx "sysupgrade-$FW_BOARD/root"; then
		FW_FMT=sysupgrade
		FW_DTB="sysupgrade-$FW_BOARD/dtb"
		FW_KERNEL="sysupgrade-$FW_BOARD/kernel"
		FW_ROOT="sysupgrade-$FW_BOARD/root"
	elif other=$(echo "$list" | sed -n 's|^sysupgrade-\([^/]*\)/.*|\1|p' | head -n 1) && [ -n "$other" ]; then
		echo "sysupgrade image for another board ($other)"
		return 1
	elif echo "$list" | grep -qx rootfs && echo "$list" | grep -qx kimage; then
		FW_FMT=factory
		FW_DTB=dtb
		FW_KERNEL=kimage
		FW_ROOT=rootfs
	else
		echo "not a firmware image for the $NIJIKA_MODEL (neither factory nor sysupgrade format)"
		return 1
	fi
	return 0
}

fw_member_size() {
	tar -tvf "$1" "$2" 2>/dev/null | awk '{ print $3; exit }'
}

fw_check() {
	local img="$1" m want got size vol limit
	[ -f "$img" ] || { echo "image not found: $img"; return 1; }

	fw_detect "$img" || return 1

	for m in "$FW_DTB" "$FW_KERNEL" "$FW_ROOT"; do
		tar -tf "$img" "$m" >/dev/null 2>&1 || {
			echo "'$m' missing in $FW_FMT image"
			return 1
		}
	done

	case "$FW_FMT" in
		factory)
			tar -tf "$img" md5.txt >/dev/null 2>&1 || { echo "md5.txt missing"; return 1; }
			for m in "$FW_DTB" "$FW_KERNEL" "$FW_ROOT"; do
				want=$(tar -xOf "$img" md5.txt | awk -v f="$m" '$2 == f || $2 == "*" f { print $1; exit }')
				got=$(tar -xOf "$img" "$m" | md5sum | cut -d' ' -f1)
				[ -n "$want" ] && [ "$want" = "$got" ] || {
					echo "md5 mismatch for '$m'"
					return 1
				}
			done
			;;
		sysupgrade)
			# fwtool verifies the trailer CRC over the whole image.
			fwtool -q -i "$FW_META" "$img" || {
				echo "sysupgrade image metadata missing or checksum mismatch"
				return 1
			}
			jsonfilter -i "$FW_META" -e '@.supported_devices[*]' | grep -qx "$NIJIKA_BOARD" || {
				echo "sysupgrade image is not for the $NIJIKA_MODEL"
				return 1
			}
			;;
	esac

	fw_check_hw "$img" || return 1

	# head closes the pipe after 4 bytes: tar's "Broken pipe" is expected
	[ "$(tar -xOf "$img" "$FW_ROOT" 2>/dev/null | head -c 4)" = "hsqs" ] || {
		echo "rootfs is not a squashfs image"
		return 1
	}

	fw_check_size "$img" || return 1

	return 0
}

# fw_check_size IMAGE: dtb, kernel and rootfs against the volumes of the bank
# fw_flash writes (the inactive one). A rootfs volume that is too small (the
# stock layout of some units: ubi_r0/ubi_r1 26284032 bytes, 207 LEBs, while
# pfl_rootfs*_sz is 0x4600000) is grown by fw_flash, as the factory installer
# does (fwu.sh), to the first of these sizes the free erase blocks allow:
# NIJIKA_ROOTFS_MAX, the image size plus 8 MiB, the image size. The overlay
# rootfs_data is in use here and keeps its erase blocks.
# Sets FW_GROW to the volume name to grow and FW_GROW_SIZE to its new size,
# or both empty.
fw_check_size() {
	local img="$1" bank m size vol limit leb free need have fit room t max="${NIJIKA_ROOTFS_MAX:-}"
	FW_GROW=""
	FW_GROW_SIZE=""
	case "$(running_bank)" in
		0) bank=1 ;;
		1) bank=0 ;;
		*) bank=0 ;;
	esac
	for m in "$FW_DTB:ubi_DTB$bank" "$FW_KERNEL:ubi_k$bank" "$FW_ROOT:ubi_r$bank"; do
		size=$(fw_member_size "$img" "${m%%:*}")
		vol=$(ubi_vol_dev "${m#*:}") || continue
		limit=$(cat "/sys/class/ubi/${vol#/dev/}/data_bytes" 2>/dev/null)
		[ -n "$limit" ] && [ -n "$size" ] && [ "$size" -gt "$limit" ] || continue
		if [ "${m%%:*}" = "$FW_ROOT" ] && [ -n "$max" ] && [ "$size" -le "$max" ]; then
			leb=$(cat /sys/class/ubi/ubi0/eraseblock_size 2>/dev/null)
			free=$(cat /sys/class/ubi/ubi0/avail_eraseblocks 2>/dev/null)
			if [ -n "$leb" ] && [ "$leb" -gt 0 ] && [ -n "$free" ]; then
				have=$(( (limit + leb - 1) / leb ))
				fit=$(( (size + leb - 1) / leb * leb ))
				room=$(( fit + 8388608 ))
				[ "$room" -gt "$max" ] && room=$max
				for t in $max $room $fit; do
					need=$(( (t + leb - 1) / leb - have ))
					[ "$need" -le "$free" ] || continue
					FW_GROW="${m#*:}"
					FW_GROW_SIZE=$t
					echo "'${m%%:*}' ($size bytes) does not fit ${m#*:} ($limit bytes): ${m#*:} is grown to $t bytes ($need of $free free erase blocks)"
					continue 2
				done
				need=$(( fit / leb - have ))
				echo "'${m%%:*}' ($size bytes) does not fit ${m#*:} ($limit bytes); growing it needs $need free erase blocks, $free available"
				return 1
			fi
		fi
		echo "'${m%%:*}' ($size bytes) does not fit ${m#*:} ($limit bytes)"
		return 1
	done
	return 0
}

# fw_check_hw IMAGE: the hardware revision the image was built for must be
# this unit (see the top of this file).
fw_check_hw() {
	local img="$1" want="" live stock
	case "$FW_FMT" in
		sysupgrade) want=$(jsonfilter -i "$FW_META" -e '@.nijika.phy_ids' 2>/dev/null) ;;
		factory) want=$(tar -xOf "$img" fwu.sh 2>/dev/null | sed -n "s/^IMG_PHY_IDS='\(.*\)'$/\1/p") ;;
	esac

	if [ -z "$want" ]; then
		# stock D-Link image: no fingerprint, check its version instead
		stock=$(tar -xOf "$img" fwu_ver 2>/dev/null | head -n 1)
		[ -z "$stock" ] || [ -z "$NIJIKA_STOCK_MATCH" ] && return 0
		case "$stock" in NijikaWrt*) return 0 ;; esac
		echo "$stock" | grep -Eq "$NIJIKA_STOCK_MATCH" && return 0
		[ -f "$FW_FORCE_FILE" ] && return 0
		echo "stock firmware $stock is not for the $NIJIKA_MODEL (touch $FW_FORCE_FILE to override)"
		return 1
	fi

	live=$(hw_phy_ids)
	[ -z "$live" ] && return 0	# not readable: nothing to compare
	[ "$live" = "$want" ] && return 0
	[ -f "$FW_FORCE_FILE" ] && return 0
	echo "image is for other hardware: switch PHY IDs '$want', this unit '$live' (touch $FW_FORCE_FILE to override)"
	return 1
}

# fw_target_info -> sets FW_TARGET (bank written by fw_flash), FW_TARGET_VER
# (its sw_version) and FW_TARGET_STOCK (1 when it holds non-NijikaWrt
# firmware, i.e. the stock D-Link fallback).
fw_target_info() {
	case "$(running_bank)" in
		0) FW_TARGET=1 ;;
		1) FW_TARGET=0 ;;
		*) FW_TARGET=""; return 1 ;;
	esac
	FW_TARGET_VER=$(nv_get "sw_version$FW_TARGET")
	case "$FW_TARGET_VER" in
		NijikaWrt*|"") FW_TARGET_STOCK=0 ;;
		*) FW_TARGET_STOCK=1 ;;
	esac
	return 0
}

# fw_check_target [replace_stock] -- never overwrite the stock firmware kept
# in the other bank unless explicitly allowed (sysupgrade -F, nijika upgrade
# --replace-stock, LuCI confirmation).
fw_check_target() {
	fw_target_info || { echo "cannot determine the running bank"; return 1; }
	if [ "$FW_TARGET_STOCK" = 1 ] && [ "$1" != 1 ]; then
		echo "bank $FW_TARGET holds the stock firmware ($FW_TARGET_VER); flashing would replace it."
		echo "To keep stock + NijikaWrt, update NijikaWrt from the stock bank with the -factory.bin image,"
		echo "or confirm replacing stock (sysupgrade -F, nijika upgrade --replace-stock)."
		return 1
	fi
	return 0
}

# Version string recorded as sw_version<n> (shown by the stock GUI too).
fw_version() {
	fw_detect "$1" >/dev/null || return 1
	case "$FW_FMT" in
		factory)
			tar -xOf "$1" fwu_ver 2>/dev/null | head -n 1 | sed 's/ *--.*$//'
			;;
		sysupgrade)
			fwtool -q -i "$FW_META" "$1" &&
				printf '%s_%s\n' "$(jsonfilter -i "$FW_META" -e '@.version.dist')" \
					"$(jsonfilter -i "$FW_META" -e '@.version.version')"
			;;
	esac
}

# fw_flash IMAGE [try|commit|none]
fw_flash() {
	local img="$1" mode="${2:-try}" cur target m member vol size ver

	fw_check "$img" || return 1

	cur=$(running_bank)
	case "$cur" in
		0) target=1 ;;
		1) target=0 ;;
		*) echo "cannot determine the running bank"; return 1 ;;
	esac

	echo "$FW_FMT image, running bank: $cur, writing bank: $target"

	# a too small rootfs volume (fw_check_size): grow it first; the volume
	# keeps its id, so root=31:8 / 31:11 stays valid
	if [ "$FW_GROW" = "ubi_r$target" ]; then
		echo "growing ubi_r$target to $FW_GROW_SIZE bytes"
		"$RTK_GLIBC" "$RTK/bin/ubirsvol" /dev/ubi0 -N "ubi_r$target" -s "$FW_GROW_SIZE" || {
			echo "growing ubi_r$target failed"
			return 1
		}
	fi

	for m in "$FW_DTB:ubi_DTB" "$FW_KERNEL:ubi_k" "$FW_ROOT:ubi_r"; do
		member="${m%%:*}"
		vol=$(ubi_vol_dev "${m#*:}$target") || {
			echo "UBI volume ${m#*:}$target not found"
			return 1
		}
		size=$(fw_member_size "$img" "$member")
		echo "writing $member ($size bytes) -> ${m#*:}$target ($vol)"
		tar -xOf "$img" "$member" | "$RTK_GLIBC" "$RTK/bin/ubiupdatevol" "$vol" -s "$size" - || {
			echo "ubiupdatevol failed for $vol"
			nv_set "sw_valid$target" 0
			return 1
		}
	done

	ver=$(fw_version "$img")
	nv_set "sw_version$target" "${ver:-unknown}"
	nv_set "sw_valid$target" 1

	case "$mode" in
		try)
			# Boot it once; stock fw_loaded.sh commits it after a good boot.
			nv_set sw_updater nijika
			nv_set sw_tryactive "$target"
			echo "bank $target will be tried on next boot (falls back to bank $cur on failure)"
			;;
		commit)
			nv_set sw_commit "$target"
			nv_set sw_active "$target"
			nv_set sw_tryactive 2
			echo "bank $target committed for next boot"
			;;
		*)
			echo "bank $target written, boot selection unchanged"
			;;
	esac
	sync
	return 0
}
