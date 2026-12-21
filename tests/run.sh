#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-only

# NijikaWrt offline regression tests: no router needed.
#
#   tests/run.sh                 every group
#   tests/run.sh parsers fwu     some groups
#
# Groups: syntax json lint origin banks parsers oltcache wrapper ucimirror spi lanmgmt apply qos dhcpstatic easymesh bridge halfbridge redial wifi ddns wireguard announce cpufreq kmod helpers stockshell bootenv fwu banner theme
# Needs busybox (the router's shell and awk) and python3 (JSON checks).
# `fwu` needs a factory image in bin/ (./build.sh). Fixtures in
# tests/fixtures/ are real A1 captures (tools/probe.sh, tools/omci-capture.sh)
# with serials and credentials removed.
#
# The host busybox may be older than the router's: busybox 1.37 awk drops
# backslashes from gsub()/sub() replacement strings, which the `lint` group
# catches statically.

TOP=$(cd "$(dirname "$0")/.." && pwd)
FIX="$TOP/tests/fixtures"
LIB="$TOP/package/nijika/files/usr/lib/nijika"
BB=$(command -v busybox) || { echo "busybox is required"; exit 2; }
PY=$(command -v python3)
W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT

pass=0 fail=0 skip=0
ok()   { pass=$((pass + 1)); printf '  [+] %s\n' "$1"; }
bad()  { fail=$((fail + 1)); printf '  [x] %s\n' "$1"; [ -n "$2" ] && printf '      %s\n' "$2"; }
skp()  { skip=$((skip + 1)); printf '  [-] %s (skipped: %s)\n' "$1" "$2"; }
# check NAME COMMAND...   (pass when the command succeeds)
check() { n="$1"; shift; if out=$("$@" 2>&1); then ok "$n"; else bad "$n" "$(echo "$out" | tail -n 3 | tr '\n' ' ')"; fi; }
# pyjson NAME FILE EXPR   (python expression over d = the parsed JSON)
pyjson() {
	[ -n "$PY" ] || { skp "$1" "no python3"; return; }
	check "$1" "$PY" -I -c "import json,sys; d=json.load(open(sys.argv[1])); assert eval(sys.argv[2]), 'assertion failed: ' + sys.argv[2]" "$2" "$3"
}

# ----------------------------------------------------------------- syntax

shell_scripts() {
	find "$TOP/package" "$TOP/scripts" "$TOP/firmware" "$TOP/tools" "$TOP/tests" -type f \
		! -path '*/fixtures/*' ! -name '*.py' ! -name '*.js' ! -name '*.json' ! -name '*.awk' \
		! -name '*.md' ! -name 'Makefile' ! -name '*.tsv' ! -name '*.txt' ! -path '*/etc/config/*' |
	while read -r f; do
		case "$(head -c 64 "$f")" in
			'#!/bin/sh'*|'#!/bin/bash'*|'# shellcheck shell='*|'# NijikaWrt'*) echo "$f" ;;
			*) case "$f" in */lib/preinit/*|*/uci-defaults/*|*/post-boot.d/*) echo "$f" ;; esac ;;
		esac
	done
}

t_syntax() {
	echo "syntax"
	local f n=0 bad_files=""
	for f in $(shell_scripts); do
		n=$((n + 1))
		if head -n 1 "$f" | grep -q bash; then
			bash -n "$f" 2>/dev/null || bad_files="$bad_files ${f#$TOP/}"
		else
			"$BB" sh -n "$f" 2>/dev/null || bad_files="$bad_files ${f#$TOP/}"
		fi
	done
	[ -z "$bad_files" ] && ok "$n shell scripts parse" || bad "shell syntax" "$bad_files"
}

# ------------------------------------------------------------------- json

t_json() {
	echo "json"
	[ -n "$PY" ] || { skp "JSON files" "no python3"; return; }
	local f
	for f in "$TOP"/package/luci-app-nijika/root/usr/share/luci/menu.d/*.json \
	         "$TOP"/package/luci-app-nijika/root/usr/share/rpcd/acl.d/*.json \
	         "$TOP"/tools/luci-mock/fixtures/*.json; do
		check "${f#$TOP/}" "$PY" -I -c "import json,sys; json.load(open(sys.argv[1]))" "$f"
	done
}

# ------------------------------------------------------------------- lint

t_lint() {
	echo "lint"
	check "chroot entry closes procd's lock fd 1000 before starting stock programs" sh -c "
		f='$TOP/package/rtk-vendor/files/usr/libexec/rtk/run'
		[ \$(grep -n '^exec 1000>&-' \"\$f\" | cut -d: -f1) -lt \$(grep -n 'chroot \"\$RTK\"' \"\$f\" | cut -d: -f1) ]"
	check "stock slogd replaced (OpenWrt logd keeps /dev/log)" sh -c "
		grep -q 'NijikaWrt placeholder' '$TOP/package/rtk-vendor/files/rtk/bin/slogd' &&
		grep -q 'lib/nijika/slogd' '$TOP/scripts/patch-vendor.sh'"
	# gsub()/sub() whose replacement string holds a backslash: busybox 1.37
	# awk (OpenWrt) drops it ("\\\"" becomes a bare quote, "\\n" an n).
	# luci-theme-footstrap: third-party, its scripts do not run on the router.
	local hits
	hits=$(grep -rnE 'g?sub\([^)]*,[[:space:]]*"[^"]*\\' "$TOP/package" "$TOP/scripts" "$TOP/firmware" \
		--include='*.awk' --include='*.sh' --include='nijika' --include='*' 2>/dev/null |
		grep -vE '^[^:]*:[0-9]+:[[:space:]]*#' | grep -v -e '/htdocs/' -e '/luci-theme-footstrap/' || true)
	[ -z "$hits" ] && ok "no backslash in gsub()/sub() replacements" || bad "backslash in gsub()/sub() replacement" "$hits"

	# device-specific values belong in devices/<id>/device.conf
	# (comments, the ${VAR:-fallback} defaults for older images and the name
	# of the original repository excepted)
	hits=$(grep -rnI 'dpn-fx3060v-a1' "$TOP/package" "$TOP/scripts" "$TOP/firmware" |
		awk '{ code = $0; sub(/^[^:]*:[0-9]+:/, "", code); sub(/(^|[ \t])#.*/, "", code)
		       gsub(/PururinCollective\/dpn-fx3060v-a1-openwrt/, "", code)
		       if (code ~ /dpn-fx3060v-a1/ && code !~ /:[-=]dlink,dpn-fx3060v-a1/) print }' || true)
	[ -z "$hits" ] && ok "no hardcoded device id outside devices/ (fallbacks excepted)" || bad "hardcoded device id" "$hits"

	# AGENTS.md sections 7 and 8
	if [ -n "$PY" ]; then
		check "no em dash, en dash or minus sign (ASCII '-')" "$PY" -I "$TOP/tests/style_check.py" dashes
		check "SPDX license identifier in every source file (GPL-2.0-only, LuCI packages Apache-2.0)" \
			"$PY" -I "$TOP/tests/style_check.py" spdx
	else
		skp "dashes, SPDX headers" "no python3"
	fi
}

# ------------------------------------------- firmware banks, build rules

# AGENTS.md sections 9 to 11: one bank keeps the stock firmware (nijika boot
# [ OK ] / [FAIL]), the build syncs and stops on old stock firmware
t_banks() {
	echo "banks (one bank keeps the stock firmware, build rules)"
	local D="$W/banks" f="$TOP/package/nijika/files/usr/sbin/nijika"
	mkdir -p "$D"
	{
		echo "nv_get() { sed -n \"s/^\$1=//p\" '$D/nv'; }"
		sed -n '/^ver_ge() {/,/^}/p' "$f"
		sed -n '/^bank_check() {/,/^}/p' "$f"
	} > "$D/bc.sh"
	bc() { # min version0 version1 -> output;rc
		printf '%s\n' "sw_version0=$2" "sw_version1=$3" > "$D/nv"
		NIJIKA_STOCK_MIN="$1" "$BB" sh -c ". '$D/bc.sh'; bank_check; echo \"rc=\$?\"" | tr '\n' ';'
	}
	check "NijikaWrt + stock V1.1.2: [ OK ]" sh -c "
		[ \"$(bc V1.1.2 NijikaWrt_r38_25.12.5 DPN-FX3060V_V1.1.2)\" = '[ OK ] bank 1: stock firmware DPN-FX3060V_V1.1.2 (minimum V1.1.2);rc=0;' ]"
	check "NijikaWrt in both banks: [FAIL]" sh -c "
		case \"$(bc V1.1.2 NijikaWrt_r38_25.12.5 NijikaWrt_r37_25.12.5)\" in
			'[FAIL] both banks hold NijikaWrt'*'rc=1;') ;; *) exit 1 ;; esac"
	check "stock bank older than the minimum: [FAIL]" sh -c "
		case \"$(bc V1.1.2 DPN-FX3060V_V1.0.9 NijikaWrt_r38_25.12.5)\" in
			'[FAIL] bank 0: stock firmware DPN-FX3060V_V1.0.9 is older than V1.1.2'*'rc=1;') ;; *) exit 1 ;; esac"
	check "versions compare by number (V1.1.10 > V1.1.2), B1 minimum V2.0.6" sh -c "
		case \"$(bc V1.1.2 DPN-FX3060V_V1.1.10 NijikaWrt_r38)\" in '[ OK ]'*'rc=0;') ;; *) exit 1 ;; esac &&
		case \"$(bc V2.0.6 NijikaWrt_r38 DPN-FX3060V_V2.0.2)\" in '[FAIL]'*'rc=1;') ;; *) exit 1 ;; esac &&
		case \"$(bc V2.0.6 DPN-FX3060V_V2.0.7 NijikaWrt_r38)\" in '[ OK ]'*'rc=0;') ;; *) exit 1 ;; esac"
	check "nijika boot prints the bank check" sh -c "
		sed -n '/^nijika_boot() {/,/^}/p' '$f' | grep -q '^[[:space:]]*bank_check\$'"
	# nijika boot swap [now] / <0|1> [now]: commit the other bank, refuse
	# sw_valid=0 and an unknown running bank, reboot only with "now"
	{
		echo "nv_get() { sed -n \"s/^\$1=//p\" '$D/nv'; }"
		echo "nv_set() { sed -i \"/^\$1=/d\" '$D/nv'; echo \"\$1=\$2\" >> '$D/nv'; }"
		echo "running_bank() { echo \"\$CUR\"; }"
		echo "die() { echo \"nijika: \$*\"; exit 1; }"
		echo "sleep() { :; }"
		echo "reboot() { echo REBOOT; }"
		sed -n '/^nijika_boot() {/,/^}/p' "$f"
	} > "$D/boot.sh"
	bs() { # running valid0 valid1 args... -> output;rc;nv
		local cur="$1" v0="$2" v1="$3"; shift 3
		printf '%s\n' sw_commit=9 sw_active=9 sw_tryactive=0 "sw_valid0=$v0" "sw_valid1=$v1" \
			sw_version0=NijikaWrt_r80 sw_version1=DPN-FX3060V_V1.1.2 > "$D/nv"
		CUR="$cur" "$BB" sh -c ". '$D/boot.sh'; nijika_boot \"\$@\"; echo \"rc=\$?\"" sh "$@" | tr '\n' ';'
		grep -E '^sw_(commit|active|tryactive)=' "$D/nv" | sort | tr '\n' ';'
	}
	check "nijika boot swap: other bank committed, no reboot" sh -c "
		case \"$(bs 0 1 1 swap)\" in
			*'Boot bank set to 1: DPN-FX3060V_V1.1.2;'*'rc=0;sw_active=1;sw_commit=1;sw_tryactive=2;') ;; *) exit 1 ;; esac &&
		case \"$(bs 0 1 1 swap)\" in *REBOOT*) exit 1 ;; esac"
	check "nijika boot swap now / toggle / 0 now: reboot, bank 1 -> 0" sh -c "
		case \"$(bs 0 1 1 swap now)\" in *'Rebooting in 3 seconds...;REBOOT;rc=0;sw_active=1;sw_commit=1;sw_tryactive=2;') ;; *) exit 1 ;; esac &&
		case \"$(bs 1 1 1 toggle)\" in *'Boot bank set to 0: NijikaWrt_r80;'*'sw_commit=0;'*) ;; *) exit 1 ;; esac &&
		case \"$(bs 1 1 1 0 now)\" in *'REBOOT;rc=0;sw_active=0;sw_commit=0;'*) ;; *) exit 1 ;; esac"
	check "nijika boot swap refuses sw_valid=0, unknown bank, bad argument" sh -c "
		case \"$(bs 0 1 0 swap now)\" in 'nijika: bank 1 is not valid (sw_valid1=0), nothing changed;sw_active=9;sw_commit=9;sw_tryactive=0;') ;; *) exit 1 ;; esac &&
		case \"$(bs '' 1 1 swap)\" in 'nijika: cannot determine the running bank'*'sw_commit=9;'*) ;; *) exit 1 ;; esac &&
		case \"$(bs 0 1 1 swap later)\" in 'nijika: usage: nijika boot <swap|0|1> [now];'*'sw_commit=9;'*) ;; *) exit 1 ;; esac"
	if command -v bash >/dev/null; then
		check "build: nijika_ver_ge" bash -c ". '$TOP/scripts/lib.sh'
			nijika_ver_ge V1.1.2 V1.1.2 && nijika_ver_ge V1.2 V1.1.9 && ! nijika_ver_ge V1.1.1 V1.1.2 && nijika_ver_ge V2.0.7 V1.1.2"
	fi
	check "build: profile minimum, extract-stock stops on older stock, sync check, rules in build.sh" sh -c "
		grep -qx \"DEVICE_STOCK_MIN='V1.1.2'\" '$TOP/devices/dpn-fx3060v-a1/device.conf' &&
		grep -q 'nijika_ver_ge \"\$sv\" \"\$DEVICE_STOCK_MIN\"' '$TOP/scripts/extract-stock.sh' &&
		grep -q 'nijika_sync_check' '$TOP/build.sh' && grep -q 'UART' '$TOP/build.sh' && grep -q 'B1: V2.0.6' '$TOP/build.sh'"

	# sysupgrade sizes (fw.sh fw_check_size): the inactive bank's volumes,
	# a too small ubi_r grown when the free erase blocks allow it
	local U="$D/ubi" fw="$TOP/package/nijika/files/usr/lib/nijika/fw.sh"
	{
		sed -n '/^ubi_vol_dev() {/,/^}/p' "$TOP/package/nijika/files/usr/lib/nijika/common.sh"
		sed -n '/^fw_member_size() {/,/^}/p' "$fw"
		sed -n '/^fw_check_size() {/,/^}/p' "$fw"
	} | sed "s|/sys/class/ubi|$U|g" > "$D/sz.sh"
	mkdir -p "$D/img/sysupgrade-b" "$U/ubi0"
	head -c 2000 /dev/zero > "$D/img/sysupgrade-b/root"
	head -c 100 /dev/zero > "$D/img/sysupgrade-b/kernel"
	head -c 10 /dev/zero > "$D/img/sysupgrade-b/dtb"
	(cd "$D/img" && "$BB" tar -cf "$D/sysupgrade.tar" sysupgrade-b)
	echo 100 > "$U/ubi0/eraseblock_size"
	n=0
	for v in ubi_DTB0:100 ubi_k0:1000 ubi_r0:1000 ubi_DTB1:100 ubi_k1:1000 ubi_r1:1000; do
		mkdir -p "$U/ubi0_$n"; echo "${v%%:*}" > "$U/ubi0_$n/name"; echo "${v#*:}" > "$U/ubi0_$n/data_bytes"
		n=$((n + 1))
	done
	sz() { # running_bank free_LEBs rootfs_max -> output;rc;grow
		echo "$2" > "$U/ubi0/avail_eraseblocks"
		NIJIKA_ROOTFS_MAX="$3" "$BB" sh -c "running_bank() { echo $1; }; . '$D/sz.sh'
			FW_DTB=sysupgrade-b/dtb FW_KERNEL=sysupgrade-b/kernel FW_ROOT=sysupgrade-b/root
			fw_check_size '$D/sysupgrade.tar'; echo \"rc=\$?;grow=\$FW_GROW\"" | tr '\n' ';'
	}
	check "sysupgrade: rootfs too big for ubi_r1 (running bank 0), grown with free erase blocks" sh -c "
		case \"$(sz 0 50 3000)\" in *'does not fit ubi_r1 (1000 bytes): ubi_r1 is grown to 3000 bytes (20 of 50 free'*'rc=0;grow=ubi_r1;') ;; *) exit 1 ;; esac"
	check "sysupgrade: running bank 1 checks ubi_r0" sh -c "
		case \"$(sz 1 50 3000)\" in *'ubi_r0 is grown'*'grow=ubi_r0;') ;; *) exit 1 ;; esac"
	check "sysupgrade: too few free erase blocks for the profile size: grown to the image size" sh -c "
		case \"$(sz 0 15 3000)\" in *'ubi_r1 is grown to 2000 bytes (10 of 15 free'*'rc=0;grow=ubi_r1;') ;; *) exit 1 ;; esac"
	check "sysupgrade: not enough free erase blocks, or bigger than the profile size: refused" sh -c "
		case \"$(sz 0 5 3000)\" in *'needs 10 free erase blocks, 5 available;rc=1;'*) ;; *) exit 1 ;; esac &&
		case \"$(sz 0 50 1500)\" in *'does not fit ubi_r1 (1000 bytes);rc=1;'*) ;; *) exit 1 ;; esac"
	check "sysupgrade: fw_flash grows the target volume before writing" sh -c "
		sed -n '/^fw_flash() {/,/^}/p' '$fw' | grep -q 'ubirsvol\" /dev/ubi0 -N \"ubi_r\$target\" -s \"\$FW_GROW_SIZE\"' &&
		grep -q 'tar -xOf \"\$img\" \"\$FW_ROOT\" 2>/dev/null | head -c 4' '$fw'"
	if [ -f "$TOP/build/stage/etc/nijika_release" ]; then
		local sdev smin
		sdev=$(sed -n "s/^NIJIKA_DEVICE='\(.*\)'$/\1/p" "$TOP/build/stage/etc/nijika_release")
		smin=$(sed -n "s/^DEVICE_STOCK_MIN=//p" "$TOP/devices/$sdev/device.conf" 2>/dev/null)
		check "staged image ($sdev): NIJIKA_STOCK_MIN recorded from its profile" \
			grep -qx "NIJIKA_STOCK_MIN=$smin" "$TOP/build/stage/etc/nijika_release"
	else
		skp "staged image" "no build/stage (./build.sh assemble)"
	fi
}

# ---------------------------------------- origin and attribution notice

# AGENTS.md section 6: a build that is not from the original repository
# shows the notice (scripts/lib.sh, scripts/assemble.sh)
t_origin() {
	echo "origin (attribution notice of forks and copies)"
	local D="$W/origin" f
	if ! command -v git >/dev/null || ! command -v bash >/dev/null; then
		skp "origin check" "no git or bash"
		return
	fi
	mkdir -p "$D"
	org() { # remote URL ("" = none, - = not a git checkout) -> origin
		rm -rf "$D/repo"; mkdir -p "$D/repo"
		if [ "$1" != - ]; then
			git -C "$D/repo" init -q
			[ -z "$1" ] || git -C "$D/repo" remote add origin "$1"
		fi
		bash -c ". '$TOP/scripts/lib.sh'; TOPDIR='$D/repo'; nijika_origin"
	}
	check "original repository (HTTPS, SSH, any case, current and former name): upstream" sh -c "
		[ \"$(org https://github.com/PururinCollective/dpn-fx3060v-openwrt.git)\" = upstream ] &&
		[ \"$(org git@github.com:pururincollective/dpn-fx3060v-openwrt)\" = upstream ] &&
		[ \"$(org https://github.com/PururinCollective/dpn-fx3060v-a1-openwrt.git)\" = upstream ] &&
		[ \"$(org https://github.com/PururinCollective/dpn-fx3060v-a1-openwrt)\" = upstream ] &&
		[ \"$(org git@github.com:PururinCollective/dpn-fx3060v-a1-openwrt.git)\" = upstream ] &&
		[ \"$(org ssh://git@github.com/pururincollective/dpn-fx3060v-a1-openwrt.git)\" = upstream ]"
	check "fork, look-alike, other host, no remote, no git: fork" sh -c "
		[ \"$(org https://github.com/someone/dpn-fx3060v-a1-openwrt.git)\" = fork ] &&
		[ \"$(org https://github.com/someone/dpn-fx3060v-openwrt.git)\" = fork ] &&
		[ \"$(org https://github.com/PururinCollective/dpn-fx3060v-openwrt-copy.git)\" = fork ] &&
		[ \"$(org https://github.com/PururinCollective/dpn-fx3060v-a1-openwrt-copy.git)\" = fork ] &&
		[ \"$(org https://example.com/PururinCollective/dpn-fx3060v-a1-openwrt.git)\" = fork ] &&
		[ \"$(org '')\" = fork ] && [ \"$(org -)\" = fork ]"
	check "notice text as AGENTS.md shows it" sh -c "
		[ \"\$(bash -c '. \"$TOP/scripts/lib.sh\"; printf \"\$NIJIKA_NOTICE_FMT\" r38 V1.1.2')\" = \
		  'Nijika Firmware r38, V1.1.2, Open PON Foundation (project lead by Anime4000/RTL960x)' ]"

	# nijika_notice_apply on copies of the pages
	for m in fork upstream; do
		mkdir -p "$D/$m/usr/share/ucode/luci/template/themes/footstrap" "$D/$m/usr/share/ucode/luci/template/themes/bootstrap" \
			"$D/$m/www/luci-static/resources/view/status/include"
		cp "$TOP/package/luci-theme-footstrap/ucode/template/themes/footstrap/sysauth.ut" \
			"$D/$m/usr/share/ucode/luci/template/themes/footstrap/"
		cp "$TOP/package/luci-app-nijika/htdocs/luci-static/resources/view/status/include/11_nijika_notice.js" \
			"$D/$m/www/luci-static/resources/view/status/include/"
		printf '%s\n' '<section hidden>' '	<form method="post" class="cbi-map">' '	</form>' '</section>' \
			> "$D/$m/usr/share/ucode/luci/template/themes/bootstrap/sysauth.ut"
	done
	bash -c ". '$TOP/scripts/lib.sh'; nijika_notice_apply '$D/fork' 'Nijika Firmware r9, V1.1.2, x <&>'; nijika_notice_apply '$D/upstream' ''"
	f="usr/share/ucode/luci/template/themes"
	check "fork: notice in the Footstrap login form, on the Bootstrap login, Status > Overview (escaped)" sh -c "
		sed -n '/<form/,/<\/form>/p' '$D/fork/$f/footstrap/sysauth.ut' |
			grep -qF '<p class=\"nijika-notice\">Nijika Firmware r9, V1.1.2, x &lt;&amp;&gt;</p>' &&
		grep -qF '<p class=\"nijika-notice\">Nijika Firmware r9, V1.1.2, x &lt;&amp;&gt;</p>' '$D/fork/$f/bootstrap/sysauth.ut' &&
		grep -qF \"var NOTICE = 'Nijika Firmware r9, V1.1.2, x <&>';\" '$D/fork/www/luci-static/resources/view/status/include/11_nijika_notice.js'"
	check "original repository: no notice, no placeholder left" sh -c "
		! grep -rq -e '@NIJIKA_NOTICE@' -e nijika-notice '$D/upstream' &&
		grep -qF \"var NOTICE = '';\" '$D/upstream/www/luci-static/resources/view/status/include/11_nijika_notice.js'"
	# the login page is a vendored file: an update without the form stops the build
	cp -a "$D/upstream" "$D/noform"
	cp "$TOP/package/luci-app-nijika/htdocs/luci-static/resources/view/status/include/11_nijika_notice.js" \
		"$D/noform/www/luci-static/resources/view/status/include/"
	echo '<section></section>' > "$D/noform/$f/footstrap/sysauth.ut"
	check "default theme without a login form: the build stops" sh -c "
		! bash -c \". '$TOP/scripts/lib.sh'; nijika_notice_apply '$D/noform' 'x'\" 2>/dev/null"
	rm -f "$D/noform/$f/footstrap/sysauth.ut"
	check "default theme without a login page: the build stops" sh -c "
		! bash -c \". '$TOP/scripts/lib.sh'; nijika_notice_apply '$D/noform' ''\" 2>/dev/null"
	check "assemble.sh runs the origin check and the notice" sh -c "
		grep -q 'origin=\$(nijika_origin)' '$TOP/scripts/assemble.sh' && grep -q 'nijika_notice_apply \"\$R\" \"\$notice\"' '$TOP/scripts/assemble.sh'"
	local st="$TOP/build/stage"
	if [ -f "$st/etc/nijika_release" ]; then
		check "staged image: origin recorded, no placeholder left" sh -c "
			grep -qE \"^NIJIKA_ORIGIN='(upstream|fork)'\$\" '$st/etc/nijika_release' &&
			! grep -rqF '@NIJIKA_NOTICE@' '$st/usr/share/ucode/luci/template' '$st/www/luci-static/resources/view/status/include'"
	else
		skp "staged image" "no build/stage (./build.sh assemble)"
	fi
}

# ---------------------------------------------------------------- parsers

t_parsers() {
	echo "parsers"
	local a="$BB awk"

	$a -v table=ATM_VC_TBL -f "$LIB/chain.awk" "$FIX/flash-get-atm_vc_tbl.txt" > "$W/chain.json"
	pyjson "chain.awk: 4 WAN records (padded 'field = value' format)" "$W/chain.json" \
		"d['num'] == 4 and len(d['records']) == 4 and d['records'][0]['vid'] == '500' and d['records'][0]['ChannelMode'] == '2' and d['records'][1]['vid'] == '600' and d['records'][3]['applicationtype'] == '1'"

	printf 'X.0:\nssid               =  two spaces\nkey                = a"b\\c\033[1mz\ttab\n' |
		$a -v table=X -f "$LIB/chain.awk" > "$W/chain2.json"
	pyjson "chain.awk: quote, backslash, tab escaped; ANSI dropped; leading space kept" "$W/chain2.json" \
		"d['records'][0]['key'] == 'a\"b\\\\c[1mz\\ttab' and d['records'][0]['ssid'] == ' two spaces'"

	printf 'LAN_IP_ADDR=192.168.0.1\nSSID=a"b\\c\nSSID=dup\nATM_VC_TBL.NUM=4\n  ID Name size\n' |
		$a -f "$LIB/kv.awk" > "$W/kv.json"
	pyjson "kv.awk: KEY=VALUE, first wins, escaping" "$W/kv.json" \
		"d['LAN_IP_ADDR'] == '192.168.0.1' and d['SSID'] == 'a\"b\\\\c' and d['ATM_VC_TBL.NUM'] == '4' and len(d) == 3"

	$a -v class=131 -f "$LIB/me.awk" "$FIX/omci-mib-131.txt" > "$W/131.json"
	pyjson "me.awk 131: multi-line ToDInfo keeps its newline" "$W/131.json" \
		"d['name'] == 'OltG' and [v for k, v in d['instances'][0]['attrs'] if k == 'ToDInfo'][0].count('\\n') == 1"
	$a -v class=171 -f "$LIB/me.awk" "$FIX/omci-mib-171.txt" > "$W/171.json"
	pyjson "me.awk 171: 5 instances, rule table lines in raw" "$W/171.json" \
		"len(d['instances']) == 5 and not d['truncated'] and d['instances'][0]['raw'].count('Filter Outer') == 5"
	$a -v class=84 -f "$LIB/me.awk" "$FIX/omci-mib-84.txt" > "$W/84.json"
	pyjson "me.awk 84: 7 VLAN filters" "$W/84.json" "len(d['instances']) == 7"
	$a -v class=262 -f "$LIB/me.awk" "$FIX/omci-mib-262.txt" > "$W/262.json"
	pyjson "me.awk 262: 31 T-CONTs" "$W/262.json" "len(d['instances']) == 31 and not d['truncated']"
	$a -v class=277 -f "$LIB/me.awk" "$FIX/omci-mib-277.txt" > "$W/277.json"
	pyjson "me.awk 277: omcicli cut-off answer flagged truncated" "$W/277.json" "d['truncated']"
	printf 'XXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXX\nGemPortCtp\nXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXX\n' |
		$a -v class=268 -f "$LIB/me.awk" > "$W/268e.json"
	pyjson "me.awk: empty table (no fibre) is complete, not truncated" "$W/268e.json" \
		"d['name'] == 'GemPortCtp' and d['instances'] == [] and not d['truncated']"

	$a -f "$LIB/qmap.awk" "$FIX/omci-dump-qmap.txt" > "$W/qmap.json"
	pyjson "qmap.awk: used queues, T-CONTs with Alloc-ID, flows" "$W/qmap.json" \
		"len(d['pq']) == 5 and len(d['tcont']) == 5 and len(d['us']) == 5 and len(d['ds']) == 7 and {'gem': 284, 'pq': '0x8004', 'flow': 1} in d['us'] and {'tcid': 1, 'meid': '0x8004', 'alloc': 285, 'gems': 1} in d['tcont']"
	# nijika wan: the listing awk of the CLI over the real A1 table
	sed -n '/^nijika_wan() {/,/^}/p' "$TOP/package/nijika/files/usr/sbin/nijika" |
		sed -n "/awk '\$/,/END { flush() }'\$/p" | sed "1d; \$s/'\$//" > "$W/wan.awk"
	"$BB" awk -f "$W/wan.awk" "$FIX/flash-get-atm_vc_tbl.txt" > "$W/wan.out" 2>&1
	check "nijika wan: PON_<VC index>, service, type, VLAN" sh -c "
		grep -qE '^0 +PON_0 +Internet +PPPoE +500 +enabled' '$W/wan.out' &&
		grep -qE '^1 +PON_1 +Other/IPTV +Bridged +600 ' '$W/wan.out' &&
		grep -qE '^2 +PON_2 +VoIP +IPoE +400 ' '$W/wan.out' &&
		grep -qE '^3 +PON_3 +TR-069 +IPoE +209 ' '$W/wan.out'"
	# vprio is the stock priority list index: 1 = 802.1p 0
	sed 's/^vprio *= 0$/vprio              = 1/' "$FIX/flash-get-atm_vc_tbl.txt" | "$BB" awk -f "$W/wan.awk" > "$W/wan1.out"
	check "nijika wan: vprio 1 (stock list index) is priority 0" grep -qE '^0 +PON_0 +Internet +PPPoE +500/p0 ' "$W/wan1.out"
}

# ----------------------------------------- OLT data of Status > Overview

t_oltcache() {
	echo "oltcache (OLT Vendor ID and VLANs, kept while the ONU is in O5)"
	local O="$W/olt"
	mkdir -p "$O/run"
	cp "$FIX/omci-mib-131.txt" "$O/131"
	cp "$FIX/omci-mib-84.txt" "$O/84"
	cp "$FIX/omci-mib-171.txt" "$O/171"
	printf 'XXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXX\nOntg\nXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXX\n' > "$O/256"
	# $O/state: ONU state, $O/<class>: answers of omcicli, $O/calls: requests
	cat > "$O/run.sh" <<EOF
. "$LIB/common.sh"; . "$LIB/omci.sh"; . "$LIB/pon.sh"
NIJIKA_LIB="$LIB"; NIJIKA_RUNDIR="$O/run"
diag() { echo "ONU state: State(\$(cat "$O/state"))"; }
omcicli() { echo "\$3" >> "$O/calls"; cat "$O/\$3"; }
sleep() { :; }
pon_olt_cached_json
EOF
	olt() { : > "$O/calls"; "$BB" sh "$O/run.sh" > "$O/$1.json" 2>"$O/err"; }
	calls() { grep -c . "$O/calls"; }

	echo O5.1 > "$O/state"
	olt first
	pyjson "O5: state, vendor, 5 VLAN tables, complete" "$O/first.json" \
		"d['state'] == 'O5.1' and d['complete'] is True and len(d['me171']['instances']) == 5 and len(d['me84']['instances']) == 7 and d['me131']['name'] == 'OltG'"
	olt second
	check "O5: second request from the cache, no omcicli" sh -c "[ $(calls) = 0 ] && cmp -s '$O/first.json' '$O/second.json'"

	# expired cache, the answer of ME 171 is cut off
	touch -d '2020-01-01 00:00:00' "$O/run/olt.json"
	head -n 20 "$FIX/omci-mib-171.txt" > "$O/171"
	olt cut
	check "O5: a cut-off answer does not replace the cache" sh -c "[ $(calls) -gt 0 ] && cmp -s '$O/first.json' '$O/cut.json'"
	# expired cache, the answer of another table
	cp "$FIX/omci-mib-84.txt" "$O/171"
	olt other
	check "O5: the answer of another table does not replace the cache" cmp -s "$O/first.json" "$O/other.json"

	# expired cache, a complete new answer
	awk '/^={8,}/ { n++ } { print } n == 2 { exit }' "$FIX/omci-mib-171.txt" > "$O/171"
	olt new
	pyjson "O5: a complete answer replaces the expired cache" "$O/new.json" "d['complete'] is True and len(d['me171']['instances']) == 1"

	echo O1.1 > "$O/state"
	olt o1
	check "not O5: read from omcicli, cache removed" sh -c "[ $(calls) = 4 ] && [ ! -e '$O/run/olt.json' ]"
	echo O5.1 > "$O/state"
	head -n 20 "$FIX/omci-mib-171.txt" > "$O/171"
	olt partial
	pyjson "O5, no cache: incomplete answer is marked" "$O/partial.json" "d['complete'] is False and d['me131']['instances']"
	check "O5: incomplete answer is not kept" [ ! -e "$O/run/olt.json" ]

	# O5 before the OLT provisions the VLANs
	printf 'XXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXX\nVlanTagFilterData\nXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXX\n' > "$O/84"
	printf 'XXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXX\nExtVlanTagOperCfgData\nXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXX\n' > "$O/171"
	olt empty
	check "O5 without VLANs: complete, not kept" sh -c "grep -q '\"complete\":true' '$O/empty.json' && [ ! -e '$O/run/olt.json' ]"
}

# --------------------------------------------- stock dnsmasq DoH wrapper

t_wrapper() {
	echo "wrapper (stock dnsmasq and dnsproxy for DNS over HTTPS, TR-069 client, SNMP agent, hostapd, upnpctrl)"
	local V="$W/dns"
	mkdir -p "$V/nijika"
	printf '#!/bin/sh\necho "$*" > %s/real.args\n' "$V" > "$V/real"
	chmod +x "$V/real"
	sed -e "s|^REAL=.*|REAL=$V/real|" -e "s|/var/nijika|$V/nijika|g" -e "s|pidof dnsproxy|pidof nijika-test-none|" \
		"$TOP/package/rtk-vendor/files/rtk/bin/dnsmasq" > "$V/wrapper"
	stock() {
		printf '%s\n' 'user=' 'local=/wpad.dlinkrouter.local./' \
			'server=202.188.18.188@175.140.7.54' 'server=2001:e68::b:68@2001:e68::1' \
			'server=/ims.tm.com.my/192.0.2.1@10.198.82.51' 'server=/acs.tm.com.my/172.21.77.221@10.149.115.4' > "$V/dnsmasq.conf"
	}
	run() { "$BB" sh "$V/wrapper" -C "$V/dnsmasq.conf" -r "$V/resolv.conf" --log-facility=/dev/null; }

	stock; echo 5054 > "$V/nijika/doh"; run
	check "DoH on: stock dnsmasq on 127.0.0.1:5054, stock config otherwise kept" sh -c "
		grep -qx 'port=5054' '$V/dnsmasq.conf' && grep -qx 'listen-address=127.0.0.1' '$V/dnsmasq.conf' &&
		grep -q '^server=202' '$V/dnsmasq.conf' && grep -q '^server=/ims.tm.com.my/' '$V/dnsmasq.conf' &&
		grep -q '^server=/acs.tm.com.my/' '$V/dnsmasq.conf' && ! grep -q no-resolv '$V/dnsmasq.conf'"
	check "DoH on: ISP domains listed for dnsproxy" sh -c "
		[ \"\$(tr '\\n' ' ' < '$V/nijika/dns-split')\" = 'wpad.dlinkrouter.local ims.tm.com.my acs.tm.com.my ' ]"
	check "real dnsmasq started with the stock arguments" grep -q -- "-C $V/dnsmasq.conf -r" "$V/real.args"
	rm -f "$V/nijika/doh"; run
	check "DoH off again: the stock config comes back" sh -c "grep -q '^server=202' '$V/dnsmasq.conf' && ! grep -q '^port=' '$V/dnsmasq.conf' && ! grep -q nijika-doh '$V/dnsmasq.conf'"
	echo 5054 > "$V/nijika/doh"; run
	check "restart without a new stock config: one port line, stock servers once" \
		sh -c "[ \$(grep -c '^port=' '$V/dnsmasq.conf') -eq 1 ] && [ \$(grep -c '^server=' '$V/dnsmasq.conf') -eq 4 ]"
	echo 'bogus' > "$V/nijika/doh"; stock; run
	check "switch file without a port: stock config unchanged" sh -c "! grep -q '^port=' '$V/dnsmasq.conf'"

	# nijika-doh with DoH off: dnsproxy is stopped and the service data
	# (name, reload trigger) is still there for rc.common to send
	{
		echo "config_load() { :; }; config_get_bool() { eval \"\$1=0\"; }; pidof() { echo 1; }"
		echo "procd_kill() { DATA=; echo kill >> '$V/doh.calls'; }; DATA=registered; initscript=nijika-doh"
		sed "1d; s|/usr/libexec/rtk/doh-apply|echo apply >> '$V/doh.calls'; :|" \
			"$TOP/package/rtk-vendor/files/etc/init.d/nijika-doh"
		echo 'start_service; echo "$DATA"'
	} > "$V/doh-init"
	: > "$V/doh.calls"
	check "DoH off: dnsproxy stopped, the service keeps its reload trigger" sh -c "
		[ \"\$('$BB' sh '$V/doh-init')\" = registered ] && [ \"\$(tr '\n' ' ' < '$V/doh.calls')\" = 'kill apply ' ]"

	# dnsproxy command line (/usr/libexec/nijika/dnsproxy-run)
	cat > "$V/functions.sh" <<'FN'
config_load() { :; }
config_get() { eval "_v=\${CFG_$2_$3-}"; [ -n "$_v" ] || _v="$4"; eval "$1=\$_v"; }
FN
	sed -e "s|^\. /lib/functions.sh|. $V/functions.sh|" \
		"$TOP/package/nijika/files/usr/libexec/nijika/dnsproxy-run" > "$V/dnsproxy-run"
	printf '%s\n' wpad.dlinkrouter.local ims.tm.com.my 'bad name;' 10.225.0.1 a..b .lead 123 > "$V/nijika/dns-split"
	NIJIKA_DNS_SPLIT="$V/nijika/dns-split" "$BB" sh "$V/dnsproxy-run" --print > "$V/dnsproxy.cmd"
	check "dnsproxy: port 53, the default resolver in parallel mode, cache, bootstrap DNS" sh -c "
		grep -q -- '--listen 0.0.0.0 --port 53 --upstream https://b.hitoha.moe/dns-query --upstream-mode parallel ' '$V/dnsproxy.cmd' &&
		grep -q -- '--cache --cache-size 1048576 --timeout 10s ' '$V/dnsproxy.cmd' &&
		grep -q -- '--bootstrap 1.1.1.1 --bootstrap 8.8.8.8' '$V/dnsproxy.cmd'"
	check "dnsproxy: ISP domains and private reverse lookups to the stock dnsmasq" sh -c "
		grep -q -- '--upstream \[/ims.tm.com.my/wpad.dlinkrouter.local/\]127.0.0.1:5054' '$V/dnsproxy.cmd' &&
		grep -q -- '--private-rdns-upstream 127.0.0.1:5054' '$V/dnsproxy.cmd' && ! grep -q 'bad' '$V/dnsproxy.cmd'"
	check "dnsproxy: IPv4 addresses and empty labels of the stock server=/.../ lines left out" sh -c "
		! grep -qE '10\\.225|a\\.\\.b|lead|/123/' '$V/dnsproxy.cmd'"
	rm -f "$V/nijika/dns-split"
	CFG_doh_resolver_url=https://dns.example/q CFG_doh_stock_port=5099 NIJIKA_DNS_SPLIT="$V/nijika/dns-split" \
		"$BB" sh "$V/dnsproxy-run" --print > "$V/dnsproxy.cmd"
	check "dnsproxy: settings from nijika.doh, no domain upstream without ISP domains" sh -c "
		grep -q -- '--upstream https://dns.example/q ' '$V/dnsproxy.cmd' &&
		grep -q -- '--private-rdns-upstream 127.0.0.1:5099' '$V/dnsproxy.cmd' && ! grep -q '\[/' '$V/dnsproxy.cmd'"
	CFG_doh_upstream="https://a.example/dns-query tls://1.1.1.1 --bad quic://dns.example" CFG_doh_upstream_mode=load_balance \
	CFG_doh_fallback="tls://9.9.9.9" CFG_doh_cache=0 CFG_doh_http3=1 CFG_doh_timeout=5 CFG_doh_ipv6_disabled=1 \
	CFG_doh_resolver_url=https://old.example/q NIJIKA_DNS_SPLIT="$V/nijika/dns-split" \
		"$BB" sh "$V/dnsproxy-run" --print > "$V/dnsproxy.cmd"
	check "dnsproxy: several upstreams, mode, fallback, no cache, HTTP/3, timeout, IPv6 off" sh -c "
		grep -q -- '--upstream https://a.example/dns-query --upstream tls://1.1.1.1 --upstream quic://dns.example --upstream-mode load_balance --fallback tls://9.9.9.9 --http3 --timeout 5s --ipv6-disabled ' '$V/dnsproxy.cmd' &&
		! grep -q -- '--cache' '$V/dnsproxy.cmd' && ! grep -q -- 'bad\|old.example' '$V/dnsproxy.cmd'"
	CFG_doh_upstream="--bad" CFG_doh_upstream_mode=bogus CFG_doh_cache_optimistic=1 CFG_doh_cache_min_ttl=30 \
	NIJIKA_DNS_SPLIT="$V/nijika/dns-split" "$BB" sh "$V/dnsproxy-run" --print > "$V/dnsproxy.cmd"
	check "dnsproxy: no valid upstream falls back to the default, unknown mode to parallel" sh -c "
		grep -q -- '--upstream https://b.hitoha.moe/dns-query --upstream-mode parallel ' '$V/dnsproxy.cmd' &&
		grep -q -- '--cache-optimistic --cache-min-ttl 30 ' '$V/dnsproxy.cmd'"

	# TR-069 client / SNMP agent: off unless their switch file exists
	for b in cwmpClient snmpd; do
		sed -e "s|^REAL=.*|REAL=$V/real|" -e "s|/var/nijika|$V/nijika|g" \
			"$TOP/package/rtk-vendor/files/rtk/bin/$b" > "$V/$b"
	done
	rm -f "$V/real.args" "$V/nijika/tr069" "$V/nijika/snmp"
	"$BB" sh "$V/cwmpClient"
	"$BB" sh "$V/snmpd" -r -L -c /var/snmpd.conf -p /var/run/snmpd.pid
	check "TR-069 client and SNMP agent stay off without their switch" sh -c "[ ! -e '$V/real.args' ]"
	: > "$V/nijika/snmp"
	"$BB" sh "$V/snmpd" -r -L -c /var/snmpd.conf -p /var/run/snmpd.pid
	check "SNMP switch on: the real snmpd runs with the stock arguments" \
		grep -qx -- "-r -L -c /var/snmpd.conf -p /var/run/snmpd.pid" "$V/real.args"
	: > "$V/nijika/tr069"; rm -f "$V/real.args"
	"$BB" sh "$V/cwmpClient"
	check "TR-069 switch on: the real cwmpClient runs" test -e "$V/real.args"

	# hostapd: BSS colour from the BSSID's last byte when the radio's
	# switch exists, once; the real hostapd gets the stock arguments
	sed -e "s|^REAL=.*|REAL=$V/real|" -e "s|^SW=.*|SW=$V/nijika|" -e "s|^PROC=.*|PROC=$V/proc|" \
		"$TOP/package/rtk-vendor/files/rtk/bin/hostapd" > "$V/hostapd"
	printf '%s\n' 'interface=wlan0' 'ssid=test' 'bssid=c8:78:7d:61:5a:2f' 'bss=wlan0-vap0' 'bssid=c8:78:7d:61:5a:30' > "$V/hostapd.conf.wlan0"
	cp "$V/hostapd.conf.wlan0" "$V/stock.conf"
	cp "$V/hostapd.conf.wlan0" "$V/hostapd.pid.wlan0"	# a pid file that looks like a config
	rm -f "$V/real.args" "$V/nijika/bss_color.wlan0"
	"$BB" sh "$V/hostapd" "$V/hostapd.conf.wlan0" -s -g /var/run/hostapd/global.wlan0 -B -P "$V/hostapd.pid.wlan0"
	check "BSS colouring off: hostapd config left as libmib wrote it" cmp -s "$V/hostapd.conf.wlan0" "$V/stock.conf"
	: > "$V/nijika/bss_color.wlan0"
	"$BB" sh "$V/hostapd" "$V/hostapd.conf.wlan0" -s -g /var/run/hostapd/global.wlan0 -B -P "$V/hostapd.pid.wlan0"
	"$BB" sh "$V/hostapd" "$V/hostapd.conf.wlan0" -s -g /var/run/hostapd/global.wlan0 -B -P "$V/hostapd.pid.wlan0"
	check "BSS colouring on: colour 48 (0x2f % 63 + 1) added once, only to the config" sh -c "
		[ \$(grep -c '^he_bss_color=48\$' '$V/hostapd.conf.wlan0') -eq 1 ] &&
		[ \$(wc -l < '$V/hostapd.conf.wlan0') -eq 6 ] && cmp -s '$V/hostapd.pid.wlan0' '$V/stock.conf'"
	check "real hostapd started with the stock arguments" grep -qx -- "$V/hostapd.conf.wlan0 -s -g /var/run/hostapd/global.wlan0 -B -P $V/hostapd.pid.wlan0" "$V/real.args"

	# Superchannel: the widest channel plan before hostapd starts (fixed
	# channel only), the previous plan written back once the switch is off
	mkdir -p "$V/proc/wlan0" "$V/proc/wlan1"
	printf 'chplan:0x76\ntxpwr_lmt:FCC\n' > "$V/proc/wlan0/chan_plan"
	printf '0x76 FCC ax ac\ntxpwr_lmt:FCC\n' > "$V/proc/wlan1/chan_plan"
	printf '%s\n' 'interface=wlan1' 'channel=14' 'bssid=c8:78:7d:61:5a:31' > "$V/hostapd.conf.wlan1"
	echo channel=0 >> "$V/hostapd.conf.wlan0"
	rm -f "$V/nijika/superchannel."* "$V/nijika/chplan."*
	"$BB" sh "$V/hostapd" "$V/hostapd.conf.wlan0" -B
	check "Superchannel off: channel plan left alone" sh -c "
		head -n 1 '$V/proc/wlan0/chan_plan' | grep -qx 'chplan:0x76' && [ ! -e '$V/nijika/chplan.wlan0' ]"
	: > "$V/nijika/superchannel.wlan0"
	"$BB" sh "$V/hostapd" "$V/hostapd.conf.wlan0" -B
	check "Superchannel with Auto channel: channel plan left alone" sh -c "
		head -n 1 '$V/proc/wlan0/chan_plan' | grep -qx 'chplan:0x76' && [ ! -e '$V/nijika/chplan.wlan0' ]"
	sed -i 's/^channel=0$/channel=173/' "$V/hostapd.conf.wlan0"
	"$BB" sh "$V/hostapd" "$V/hostapd.conf.wlan0" -B
	check "Superchannel on 5 GHz: plan 0x1B, the driver's plan 0x76 kept" sh -c "
		grep -qx 0x1B '$V/proc/wlan0/chan_plan' && grep -qx 0x76 '$V/nijika/chplan.wlan0'"
	"$BB" sh "$V/hostapd" "$V/hostapd.conf.wlan0" -B
	check "Superchannel again: the kept plan is still the driver's own" grep -qx 0x76 "$V/nijika/chplan.wlan0"
	: > "$V/nijika/superchannel.wlan1"
	"$BB" sh "$V/hostapd" "$V/hostapd.conf.wlan1" -B
	check "Superchannel on 2.4 GHz: plan 0x23, the plan of a country entry kept" sh -c "
		grep -qx 0x23 '$V/proc/wlan1/chan_plan' && grep -qx 0x76 '$V/nijika/chplan.wlan1'"
	rm -f "$V/nijika/superchannel.wlan0"
	"$BB" sh "$V/hostapd" "$V/hostapd.conf.wlan0" -B
	check "Superchannel off again: the kept plan written back" sh -c "
		grep -qx 0x76 '$V/proc/wlan0/chan_plan' && [ ! -e '$V/nijika/chplan.wlan0' ] && grep -qx -- '$V/hostapd.conf.wlan0 -B' '$V/real.args'"

	# TWT: twt_enable mib of every interface of the config once hostapd is
	# up, 1 with the radio's switch, 0 without; interfaces the driver does
	# not know are skipped
	sed -e "s|^REAL=.*|REAL=$V/real|" -e "s|^SW=.*|SW=$V/nijika|" -e "s|^PROC=.*|PROC=$V/proc|" \
		-e "s|^IWPRIV=.*|IWPRIV=$V/iwpriv|" \
		"$TOP/package/rtk-vendor/files/rtk/bin/hostapd" > "$V/hostapd-twt"
	printf '#!/bin/sh\necho "$*" >> "%s"\n' "$V/iwpriv.log" > "$V/iwpriv"; chmod +x "$V/iwpriv"
	mkdir -p "$V/proc/wlan0-vap0"
	printf '%s\n' 'interface=wlan0' 'bssid=c8:78:7d:61:5a:2f' 'bss=wlan0-vap0' 'bss=wlan0-vap1' > "$V/hostapd.conf.wlan0"
	rm -f "$V/iwpriv.log" "$V/real.args" "$V/nijika/twt."*
	: > "$V/nijika/twt.wlan0"
	"$BB" sh "$V/hostapd-twt" "$V/hostapd.conf.wlan0" -B
	check "TWT on: twt_enable=1 on the radio and its SSIDs, after hostapd" sh -c "
		[ \"\$(tr '\n' ';' < '$V/iwpriv.log')\" = 'wlan0 set_mib twt_enable=1;wlan0-vap0 set_mib twt_enable=1;' ] &&
		grep -qx -- '$V/hostapd.conf.wlan0 -B' '$V/real.args'"
	rm -f "$V/iwpriv.log" "$V/nijika/twt.wlan0"
	"$BB" sh "$V/hostapd-twt" "$V/hostapd.conf.wlan0" -B
	check "TWT off: twt_enable=0 written back" sh -c "
		[ \"\$(tr '\n' ';' < '$V/iwpriv.log')\" = 'wlan0 set_mib twt_enable=0;wlan0-vap0 set_mib twt_enable=0;' ]"
	rmdir "$V/proc/wlan0-vap0"

	# Wireless Experimental: the country is libmib's (flash
	# HW_WLAN0_COUNTRYSTR, /usr/libexec/rtk/wifi-country); the wrapper leaves
	# country_code= alone and writes no country to the driver
	printf '%s\n' 'interface=wlan1' 'channel=6' 'country_code=US' 'ieee80211d=1' > "$V/hostapd.conf.wlan1"
	cp "$V/hostapd.conf.wlan1" "$V/stock1.conf"
	rm -f "$V/nijika/bss_color.wlan1" "$V/nijika/superchannel.wlan1" "$V/nijika/chplan.wlan1"
	: > "$V/proc/wlan1/country_code"
	"$BB" sh "$V/hostapd-twt" "$V/hostapd.conf.wlan1" -B
	check "country: country_code= left as libmib wrote it, nothing written to the driver" sh -c "
		cmp -s '$V/hostapd.conf.wlan1' '$V/stock1.conf' && [ ! -s '$V/proc/wlan1/country_code' ] &&
		! grep -v '^[[:space:]]*#' '$TOP/package/rtk-vendor/files/rtk/bin/hostapd' | grep -qi country"

	# upnpctrl: every copy of the IGD port's LAN rule goes before up/down
	# (the stock one never deletes it); iptables keeps a count of copies
	printf '#!/bin/sh\n[ "$*" = "-D INPUT -i br0 -p TCP --dport 52869 -j ACCEPT" ] || exit 2\nn=$(cat %s/rules)\n[ "$n" -gt 0 ] || exit 1\necho $((n - 1)) > %s/rules\n' "$V" "$V" > "$V/iptables"
	chmod +x "$V/iptables"
	sed -e "s|^REAL=.*|REAL=$V/real|" -e "s|/bin/iptables|$V/iptables|" \
		"$TOP/package/rtk-vendor/files/rtk/bin/upnpctrl" > "$V/upnpctrl"
	echo 3 > "$V/rules"; rm -f "$V/real.args"
	"$BB" sh "$V/upnpctrl" down ppp0 br0
	check "upnpctrl down: every copy of the 52869 rule removed, then the real one" sh -c "
		[ \"\$(cat '$V/rules')\" = 0 ] && grep -qx 'down ppp0 br0' '$V/real.args'"
	echo 1 > "$V/rules"
	"$BB" sh "$V/upnpctrl" sync
	check "upnpctrl sync: the rule is left alone" sh -c "[ \"\$(cat '$V/rules')\" = 1 ] && grep -qx sync '$V/real.args'"

	# factory reset: firstboot runs the stock reset, then fstools'
	# factoryreset; nothing when the question is answered no
	local R="$TOP/package/rtk-vendor/files/usr/libexec/rtk"
	printf '#!/bin/sh\necho "stock-reset" >> %s/fb.calls\n' "$V" > "$V/stock-reset"
	printf '#!/bin/sh\necho "factoryreset $*" >> %s/fb.calls\n' "$V" > "$V/factoryreset"
	chmod +x "$V/stock-reset" "$V/factoryreset"
	sed -e "s|/usr/libexec/rtk/stock-reset|$V/stock-reset|" -e "s|/sbin/factoryreset|$V/factoryreset|" "$R/firstboot" > "$V/firstboot"
	fb() { : > "$V/fb.calls"; echo "$1" | "$BB" sh "$V/firstboot" $2 >/dev/null; echo "rc=$?" >> "$V/fb.calls"; tr '\n' ';' < "$V/fb.calls"; }
	check "firstboot -r -y (LuCI): stock reset, then factoryreset -r -y" sh -c "[ \"$(fb '' '-r -y')\" = 'stock-reset;factoryreset -r -y;rc=0;' ]"
	check "firstboot, answered no: nothing reset" sh -c "[ \"$(fb n '')\" = 'rc=1;' ]"
	check "firstboot, answered y: stock reset, then factoryreset -y" sh -c "[ \"$(fb y '')\" = 'stock-reset;factoryreset -y;rc=0;' ]"
	# stock-reset: the stock GUI's Restore Default, committed; nothing
	# without the stock stack
	sr() { : > "$V/sr.calls"
		sed -e "s|^\. /usr/lib/nijika/common.sh|vendor_up() { $1; }; rtk() { echo \"\$*\" >> '$V/sr.calls'; }; logger() { :; }|" "$R/stock-reset" > "$V/sr.sh"
		"$BB" sh "$V/sr.sh" 2>/dev/null; echo "rc=$?" >> "$V/sr.calls"; tr '\n' ';' < "$V/sr.calls"; }
	check "stock-reset: rtk-apply factory-reset (reset_cs_to_default), then commit" sh -c "[ \"$(sr true)\" = '/bin/rtk-apply factory-reset;/bin/mib commit cs now;rc=0;' ]"
	check "stock-reset without the stock stack: nothing, rc 1" sh -c "[ \"$(sr false)\" = 'rc=1;' ]"
	check "no 'flash default hs' anywhere (hs: MAC, PON identity, WiFi calibration)" sh -c "
		! grep -rnE '^[^#]*flash default hs' '$TOP/package' '$TOP/scripts'"
}

# ------------------------------------------------- /etc/config/rtk quoting

t_ucimirror() {
	echo "ucimirror (/etc/config/rtk quoting)"
	local f="$TOP/package/rtk-vendor/files/usr/libexec/rtk/uci-mirror"
	{
		sed -n '/^to_uci()/,/^}/p' "$f"
		sed -n '/^from_uci()/,/^}/p' "$f" | sed 's|/sbin/uci -q -c "$UCI_DIR" show rtk|cat "$UCI_SHOW"|'
		sed -n '/^changed()/,/^}/p' "$f"
	} > "$W/um.sh"
	printf '%s\n' "mib.LAN_IP_ADDR=192.168.0.1" "mib.Q=a'b c" "ATM_VC_TBL_0.vid=500" > "$W/um.in"
	"$BB" sh -c ". '$W/um.sh'; to_uci < '$W/um.in'" > "$W/um.conf"
	check "to_uci: sections and quoting" sh -c "
		grep -qx \"config mib 'mib'\" '$W/um.conf' && grep -qx \"config ATM_VC_TBL 'ATM_VC_TBL_0'\" '$W/um.conf' &&
		grep -qxF \"	option Q 'a'\\\\''b c'\" '$W/um.conf'"
	printf '%s\n' "rtk.mib=mib" "rtk.mib.LAN_IP_ADDR='192.168.0.2'" "rtk.mib.Q='a'\\''b c'" "rtk.ATM_VC_TBL_0.vid='500'" > "$W/um.show"
	UCI_SHOW="$W/um.show" "$BB" sh -c ". '$W/um.sh'; from_uci" > "$W/um.cur"
	check "from_uci: unquotes uci show (quote inside a value)" grep -qxF "mib.Q=a'b c" "$W/um.cur"
	"$BB" sh -c ". '$W/um.sh'; changed '$W/um.in' '$W/um.cur'" > "$W/um.chg"
	check "changed: only the edited option" sh -c "[ \"\$(cat '$W/um.chg')\" = 'mib.LAN_IP_ADDR=192.168.0.2' ]"
	# reload_config's record of the rtk file (/etc/init.d/boot takes it
	# before the mirror writes the file): replaced, the others kept
	sed -n '/^baseline()/,/^}/p' "$f" | sed 's|/sbin/uci -q -c "$UCI_DIR" show rtk|cat "$UCI_SHOW"|' > "$W/bl.sh"
	printf '%s\n' "0123456789abcdef0123456789abcdef  /var/run/config.check/network" \
		"ffffffffffffffffffffffffffffffff  /var/run/config.check/rtk" > "$W/config.md5"
	UCI_SHOW="$W/um.show" RELOAD_MD5="$W/config.md5" "$BB" sh -c ". '$W/bl.sh'; baseline"
	sum=$("$BB" md5sum < "$W/um.show"); sum=${sum%% *}
	check "baseline: rtk's reload_config record is the file as written, other records kept" sh -c "
		grep -qx '0123456789abcdef0123456789abcdef  /var/run/config.check/network' '$W/config.md5' &&
		grep -qx '$sum  /var/run/config.check/rtk' '$W/config.md5' && [ \$(wc -l < '$W/config.md5') -eq 2 ]"
	rm -f "$W/config.md5"
	UCI_SHOW="$W/um.show" RELOAD_MD5="$W/config.md5" "$BB" sh -c ". '$W/bl.sh'; baseline"
	check "baseline: no record yet (no reload_config ran): rtk's alone" sh -c "
		[ \"\$(cat '$W/config.md5')\" = '$sum  /var/run/config.check/rtk' ]"
}

# ------------------------------------------- stock SPI firewall switches

t_spi() {
	echo "spi (stock SPI firewall MIB pinning)"
	local f="$TOP/package/rtk-vendor/files/usr/libexec/rtk/spi-firewall" D="$W/spi"
	mkdir -p "$D"
	{
		sed -n '/^pin()/,/^}/p' "$f"
		sed -n '/^spi_apply()/,/^}/p' "$f"
	} > "$D/lib.sh"
	# spi MIB-STATE V4-MODE V6-MODE [readonly] -> the flash writes
	spi() {
		printf '%s\n' $1 > "$D/mib"; : > "$D/writes"
		"$BB" sh -c "
			logger() { :; }
			mib_get() { sed -n \"s/^\$1=//p\" '$D/mib'; }
			mib_set() { [ -z '$4' ] || return 1; echo \"\$1=\$2\" >> '$D/writes'; }
			. '$D/lib.sh'; changed=0
			spi_apply '$2' ''; spi_apply '$3' V6_" >/dev/null 2>&1
		tr '\n' ' ' < "$D/writes"
	}
	local factory='IPF_IN_ACTION=0 IPF_OUT_ACTION=1 V6_IPF_IN_ACTION=0 V6_IPF_OUT_ACTION=1'
	local open='IPF_IN_ACTION=1 IPF_OUT_ACTION=1 V6_IPF_IN_ACTION=1 V6_IPF_OUT_ACTION=1'
	local trap='IPF_IN_ACTION=0 IPF_OUT_ACTION=0 V6_IPF_IN_ACTION=0 V6_IPF_OUT_ACTION=0'
	check "factory -> off/off: only the two incoming switches written" sh -c \
		"[ \"$(spi "$factory" off off)\" = 'IPF_IN_ACTION=1 V6_IPF_IN_ACTION=1 ' ]"
	check "already off: nothing written" sh -c "[ -z \"$(spi "$open" off off)\" ]"
	check "outgoing lock-out -> on/on: outgoing allowed again, incoming kept" sh -c \
		"[ \"$(spi "$trap" on on)\" = 'IPF_OUT_ACTION=1 V6_IPF_OUT_ACTION=1 ' ]"
	check "keep: nothing written, even from the lock-out state" sh -c "[ -z \"$(spi "$trap" keep keep)\" ]"
	check "per family: off for IPv4, stock default for IPv6" sh -c \
		"[ \"$(spi "$open" off on)\" = 'V6_IPF_IN_ACTION=0 ' ]"
	check "unknown mode: nothing written" sh -c "[ -z \"$(spi "$factory" disabled '')\" ]"
	check "flash set failing: no partial state recorded" sh -c "[ -z \"$(spi "$factory" off off readonly)\" ]"
}

# ---------------------------------------------------- live apply layer

t_apply() {
	echo "apply (stock config changes -> rtk-apply, like the boa forms)"
	local D="$W/apply"
	mkdir -p "$D"
	# stubs: rtk records its arguments, mib_get reads a file, uci answers
	# nijika.vendor.live_apply, logger records what would be logged
	{
		echo "rtk() { echo \"\$*\" >> '$D/calls'; }"
		echo "logger() { [ \"\$1\" = -t ] && shift 2; echo \"\$*\" >> '$D/log'; }"
		echo "mib_get() { sed -n \"s/^\$1=//p\" '$D/mib'; }"
		echo "uci() { cat '$D/live' 2>/dev/null; }"
		echo ". '$LIB/apply.sh'"
	} > "$D/env.sh"
	areas() { printf '%s\n' "$@" | "$BB" sh -c ". '$D/env.sh'; apply_areas"; }
	check "keys -> areas: WAN records first, then fixed order, no repeats" sh -c "[ \"$(areas WLAN_MBSSIB_TBL.0.ssid IPF_IN_ACTION ATM_VC_TBL.0.vid ATM_VC_TBL.0.MTU LAN_IP_ADDR SSID ATM_VC_TBL.2.vid)\" = 'wan:0 wan:2 firewall lan wlan' ]"
	check "GPON and unknown keys: loid, ploam, reboot" sh -c "[ \"$(areas GPON_SN LOID_PASSWD GPON_PLOAM_PASSWD LOID)\" = 'loid ploam reboot' ]"
	check "wlan0 keys without the WLAN_ prefix are WiFi" sh -c "[ \"$(areas CHANNEL AUTO_CHANNEL HIDDEN_SSID SSID WLAN_RFPOWER_SCALE DTIM_PERIOD)\" = 'wlan' ]"
	check "band steering and EasyMesh keys restart WiFi" sh -c "[ \"$(areas WIFI_STA_CONTROL MAP_DEVICE_NAME)\" = 'wlan' ]"
	check "LAN page keys: port, LAN, snooping, LAN<->WiFi blocking" sh -c "[ \"$(areas SW_PORT_TBL.3.Enable MP_MODE WLAN_BLOCK_ETH2WIR LAN_IP_ADDR)\" = 'port:3 lan snooping wlanblock' ]"
	check "device type / OLT mode: one OMCI restart, after the PLOAM" sh -c "[ \"$(areas OMCI_OLT_MODE GPON_PLOAM_PASSWD DEVICE_TYPE)\" = 'ploam omci' ]"
	check "LAN IPv6 keys: ipv6lan (formRadvdSetup, formDhcpv6), after the LAN" sh -c "[ \"$(areas DHCPV6_MODE V6_RADVD_ENABLE LAN_IP_ADDR DHCPV6S_DEFAULT_LEASE)\" = 'lan ipv6lan' ]"
	check "SPI keys are firewall (IPv4, IPv6, session, MAC, DMZ, rules)" sh -c "[ \"$(areas V6_IPF_OUT_ACTION V6_SESSION_FW_ENABLE MACF_IN_ACTION DMZ_IP IP_PORT_FILTER_TBL.1.dip)\" = 'firewall' ]"
	run() { # live_apply code -> rtk calls and the return code, one line
		: > "$D/calls"; : > "$D/log"; printf '%s' "$1" > "$D/live"
		printf '%s\n' 'LOID=TM12345' 'LOID_PASSWD=' 'GPON_PLOAM_PASSWD=s3cret' > "$D/mib"
		"$BB" sh -c ". '$D/env.sh'; $2; echo \"rc=\$?\" >> '$D/calls'"
		tr '\n' ';' < "$D/calls"
	}
	check "port forwarding keys: portfw, after the firewall (DMZ)" sh -c "[ \"$(areas PORT_FW_TBL.0.IP DMZ_IP PORT_FW_ENABLE)\" = 'firewall portfw' ]"
	check "QoS keys and tables: qos, after port forwarding, before the LAN" sh -c "[ \"$(areas ENABLE_QOS IP_QOS_TBL.0.Name LAN_IP_ADDR PORT_FW_ENABLE QOS_DOWNSTREAM_POLICY TOTAL_DOWNSTREAM_BANDWIDTH IP_QOS_TC_TBL.1.rate)\" = 'portfw qos lan' ]"
	check "qos as the stock QoS forms: stopIPQ before the write, take_qos_effect after" sh -c "[ \"$(run 1 "apply_before qos; echo WRITE >> '$D/calls'; apply_after qos")\" = '/bin/rtk-apply qos-stop;WRITE;/bin/rtk-apply qos;rc=0;' ]"
	check "DHCP static lease table: dhcp after the LAN keys, left out with them (lan restarts the DHCP server)" sh -c "[ \"$(areas MAC_BASE_DHCP_TBL.0.ipAddr SSID)|$(areas MAC_BASE_DHCP_TBL.1.macAddr LAN_DHCP_POOL_END)\" = 'dhcp wlan|lan' ]"
	check "dhcp as formmacBase: restart_dhcp after the write" sh -c "[ \"$(run 1 "apply_before dhcp; echo WRITE >> '$D/calls'; apply_after dhcp")\" = 'WRITE;/bin/rtk-apply dhcp;rc=0;' ]"
	check "UPnP keys: upnp, after the LAN, before WiFi" sh -c "[ \"$(areas UPNP_EXT_ITF SSID UPNP LAN_IP_ADDR)\" = 'lan upnp wlan' ]"
	check "upnp as formUpnp: restart_upnp after the write, nothing before" sh -c "[ \"$(run 1 "apply_before upnp; echo WRITE >> '$D/calls'; apply_after upnp")\" = 'WRITE;/bin/rtk-apply upnp;rc=0;' ]"
	check "WAN mode change: wan-mode before the record comes up" sh -c "[ \"$(areas ATM_VC_TBL.1.ChannelMode ATM_VC_TBL.1.vid ATM_VC_TBL.0.MTU)\" = 'wanmode:1 wan:0 wan:1' ]"
	check "wan-mode, then wan-up, nothing before the write" sh -c "[ \"$(run 1 "apply_before wanmode:1 wan:1; echo WRITE >> '$D/calls'; apply_after wanmode:1 wan:1")\" = '/bin/rtk-apply wan-down 1;WRITE;/bin/rtk-apply wan-mode 1;/bin/rtk-apply wan-up 1;rc=0;' ]"
	check "WAN edit: wan-down before the write, wan-up after" sh -c "[ \"$(run 1 "apply_before wan:0 firewall; echo WRITE >> '$D/calls'; apply_after wan:0 firewall")\" = '/bin/rtk-apply wan-down 0;WRITE;/bin/rtk-apply wan-up 0;/bin/rtk-apply firewall;rc=0;' ]"
	check "GPON as formgponConf: omcicli LOID, PLOAM, then OMCI restart" sh -c "[ \"$(run 1 'apply_after loid ploam')\" = '/bin/omcicli set loid TM12345;/bin/rtk-apply gpon-ploam s3cret;/bin/rtk-apply gpon-omci;rc=0;' ]"
	check "the PLOAM password is never logged" sh -c "! grep -q s3cret '$D/log'"
	check "omci: restartOMCIsettings only" sh -c "[ \"$(run 1 'apply_after omci')\" = '/bin/rtk-apply gpon-omci;rc=0;' ]"
	check "reboot area: the live parts run, return 1" sh -c "[ \"$(run 1 'apply_after wlan reboot')\" = '/bin/rtk-apply wlan;rc=1;' ]"
	check "live_apply=0: nothing runs, reboot needed" sh -c "[ \"$(run 0 'apply_before wan:0; apply_after wan:0 wlan')\" = 'rc=1;' ]"
	check "live_apply=0, nothing written: no reboot" sh -c "[ \"$(run 0 'apply_after')\" = 'rc=0;' ]"
}

# ------------------------------------------------------------------- qos

# Network > QoS (qos.sh): records in the encoding of the stock V1.1.2 QoS
# forms (docs/BOA.md, IP QoS)
t_qos() {
	echo "qos (stock IP QoS records, as the stock forms write them)"
	local D="$W/qos"
	mkdir -p "$D"
	q() { # FUNCTION [ARG...] -- r_VAR=value...: the output as one line, or "ERR <message>"
		local fn="$1" a=""
		shift
		while [ $# -gt 0 ] && [ "$1" != -- ]; do a="$a $1"; shift; done
		[ "$1" = -- ] && shift
		if env "$@" "$BB" sh -c ". '$LIB/qos.sh'; $fn$a" > "$D/out" 2> "$D/err"; then
			tr '\n' ';' < "$D/out"
		else
			echo "ERR $(cat "$D/err")"
		fi
	}
	is() { [ "$1" = "$2" ] || { echo "got: $1"; return 1; }; }
	check "rule by source IP: TCP+UDP bits, prefix length, DSCP EF remark, zeroed fields left out" is \
		"$(q qos_rule_fields -- r_name=gaming_pc r_direction=0 r_ipver=1 r_classtype=0 r_proto=3 r_sip=192.168.0.50 r_smask=32 r_prio=1 r_mdscp=185 r_order=1)" \
		'Name=gaming_pc;IPVersion=1;Enable=1;Prior=1;OutInf=65535;QoSOrder=1;m_dscp=185;Protocol=3;SrcIP=192.168.0.50;SrcMask=32;'
	check "connection type rule: applicationtype only (VOICE 8)" is \
		"$(q qos_rule_fields -- r_name=voice r_direction=0 r_ipver=1 r_classtype=1 r_conntype=8 r_prio=1 r_proto=3 r_sip=10.0.0.1)" \
		'Name=voice;IPVersion=1;classtype=1;Enable=1;Prior=1;OutInf=65535;applicationtype=8;'
	check "downstream IPv6 rule: port, MAC as 12 hex digits, 802.1p as value + 1" is \
		"$(q qos_rule_fields -- r_name=nas r_direction=1 r_ipver=2 r_classtype=0 r_proto=1 r_dip6=2001:db8::10 r_dip6len=128 r_dport=443 r_smac=AA:BB:CC:00:11:22 r_prio=3 r_m1p=6 r_vlan1p=1 r_outif=65536)" \
		'Name=nas;direction=1;IPVersion=2;Enable=1;Prior=3;OutInf=65536;m_1p=6;Protocol=1;vlan1p=1;DstIP6=2001:db8::10;DstIP6PrefixLen=128;DstPort=443;SMac=aabbcc001122;'
	starts() { # PREFIX OUTPUT [PREFIX OUTPUT...]: every OUTPUT starts with its PREFIX
		while [ $# -ge 2 ]; do
			case "$2" in "$1"*) ;; *) echo "got: $2"; return 1 ;; esac
			shift 2
		done
	}
	check "rejected like the stock page: name, port without TCP/UDP, nothing to match" starts \
		'ERR rule name' "$(q qos_rule_fields -- 'r_name=a b' r_direction=0 r_ipver=1 r_classtype=0 r_proto=1 r_prio=1)" \
		"ERR Please don't set Port" "$(q qos_rule_fields -- r_name=x r_direction=0 r_ipver=1 r_classtype=0 r_proto=4 r_dport=80 r_prio=1)" \
		'ERR Please set rule match information!' "$(q qos_rule_fields -- r_name=x r_direction=0 r_ipver=1 r_classtype=0 r_prio=1)"
	check "rejected: DSCP not a stock code, queue 0, unknown connection type, bad address" starts \
		'ERR DSCP' "$(q qos_rule_fields -- r_name=x r_direction=0 r_ipver=1 r_classtype=0 r_dscp=184 r_prio=1)" \
		'ERR priority' "$(q qos_rule_fields -- r_name=x r_direction=0 r_ipver=1 r_classtype=0 r_proto=1 r_prio=0)" \
		'ERR connection type' "$(q qos_rule_fields -- r_name=x r_direction=0 r_ipver=1 r_classtype=1 r_conntype=5 r_prio=1)" \
		'ERR source IPv4' "$(q qos_rule_fields -- r_name=x r_direction=0 r_ipver=1 r_classtype=0 r_sip=192.168.0.256 r_prio=1)"
	check "traffic control: entryid, kbit/s rate, IPv4 source" is \
		"$(q qos_tc_fields -- r_entryid=1 r_ipver=1 r_direction=1 r_proto=0 r_sip=192.168.0.60 r_smask=32 r_rate=10240)" \
		'entryid=1;ifIndex=65535;IPVersion=1;direction=1;rate=10240;Srcip=192.168.0.60;srcmask=32;'
	check "traffic control IPv4/IPv6: both address families written" is \
		"$(q qos_tc_fields -- r_entryid=2 r_ipver=3 r_direction=0 r_sip=10.0.0.1 r_sip6=2001:db8::1 r_sip6len=64 r_rate=512)" \
		'entryid=2;ifIndex=65535;IPVersion=3;rate=512;Srcip=10.0.0.1;SrcIP6=2001:db8::1;SrcIP6PrefixLen=64;'
	check "traffic control: a rate that is not a multiple of 512 is refused (stock message)" is \
		"$(q qos_tc_fields -- r_entryid=1 r_ipver=1 r_direction=0 r_rate=1000)" \
		'ERR Speed rate 1000kbs is invalid! Please enter the multiple of 512!'
	check "queues: WRR weight, a WRR queue of weight 0 is off, CAR rate, strict priority only enable" is \
		"$(q qos_queue_fields up 1 -- r_enable=1 r_weight=40)|$(q qos_queue_fields up 1 -- r_enable=1 r_weight=0)|$(q qos_queue_fields up 2 -- r_enable=1 r_car=2048)|$(q qos_queue_fields up 0 -- r_enable=0 r_weight=40)" \
		'weight=40;enable=1;|weight=0;enable=0;|car=2048;enable=1;|enable=0;'
	check "downstream queues: WLAN priority with strict priority, no CAR policy" is \
		"$(q qos_queue_fields down 0 -- r_enable=1 r_wifi=3)|$(q qos_queue_fields down 2 -- r_enable=1 | cut -c1-3)" \
		'wifiPrior=3;enable=1;|ERR'
	check "scalars: only the QoS keys, only the values the stock pages write" "$BB" sh -c ". '$LIB/qos.sh'
		qos_mib_ok QOS_POLICY 2 && ! qos_mib_ok QOS_POLICY 3 && qos_mib_ok QOS_DOWNSTREAM_POLICY 1 &&
		! qos_mib_ok QOS_DOWNSTREAM_POLICY 2 && qos_mib_ok TOTAL_BANDWIDTH 45000 && ! qos_mib_ok TOTAL_BANDWIDTH 0 &&
		qos_mib_ok ENABLE_1P 2 && ! qos_mib_ok ENABLE_DSCP_MARK 2 && ! qos_mib_ok LAN_IP_ADDR 1"
	pyjson "menu: Network > QoS after DMZ" "$TOP/package/luci-app-nijika/root/usr/share/luci/menu.d/luci-app-nijika.json" \
		"d['admin/network/qos']['action']['path'] == 'nijika/qos' and d['admin/network/qos']['order'] > d['admin/network/dmz']['order']"
	pyjson "ACL: qos_get to read, qos_set to write" "$TOP/package/luci-app-nijika/root/usr/share/rpcd/acl.d/luci-app-nijika.json" \
		"'qos_get' in d['luci-app-nijika']['read']['ubus']['nijika'] and 'qos_set' in d['luci-app-nijika']['write']['ubus']['nijika']"
}

# ------------------------------------------------------------ dhcpstatic

# Network > LAN, DHCP lease tab: rpcd macbase_set (stock MAC-Based
# Assignment, formmacBase, MAC_BASE_DHCP_TBL; docs/BOA.md) and dhcp_clients
# (stock Active DHCP Clients, rtk-apply dhcp-clients) under the router's
# busybox and jshn, the vendor stack stubbed
t_dhcpstatic() {
	echo "dhcpstatic (DHCP static leases: MAC_BASE_DHCP_TBL, as formmacBase)"
	local D="$W/dhcpstatic" R="$TOP/build/stage"
	is() { [ "$1" = "$2" ] || { echo "got: $1"; return 1; }; }
	mkdir -p "$D/run"
	pyjson "menu: static leases on Network > LAN (DHCP lease tab), no page of their own" "$TOP/package/luci-app-nijika/root/usr/share/luci/menu.d/luci-app-nijika.json" \
		"d['admin/network/lan']['action']['path'] == 'nijika/lan' and not any(k.endswith('/dhcpstatic') for k in d)"
	local lanjs="$TOP/package/luci-app-nijika/htdocs/luci-static/resources/view/nijika/lan.js"
	check "LAN page: tabs LAN, DHCP server, DHCP lease; active clients above the static table" sh -c "
		grep -q \"s.tab('lease', _('DHCP lease'))\" '$lanjs' &&
		[ \$(grep -n \"SectionValue, '_clients'\" '$lanjs' | cut -d: -f1) -lt \$(grep -n \"SectionValue, '_leases'\" '$lanjs' | cut -d: -f1) ] &&
		[ ! -e '${lanjs%/*}/dhcpstatic.js' ]"
	pyjson "ACL: macbase_get, dhcp_clients to read, macbase_set to write" "$TOP/package/luci-app-nijika/root/usr/share/rpcd/acl.d/luci-app-nijika.json" \
		"{'macbase_get', 'dhcp_clients'} <= set(d['luci-app-nijika']['read']['ubus']['nijika']) and 'macbase_set' in d['luci-app-nijika']['write']['ubus']['nijika']"
	if ! command -v qemu-aarch64-static >/dev/null || [ ! -f "$R/usr/share/libubox/jshn.sh" ] || [ ! -x "$R/usr/bin/jshn" ]; then
		skp "macbase_set" "no qemu-aarch64-static or build/stage"
		return
	fi
	# the methods without the dispatcher; the stock flash keeps NUM in a file
	sed -e '/^case "\$1" in$/,$d' -e "s|^\. /usr/share/libubox/jshn.sh|. '$R/usr/share/libubox/jshn.sh'|" \
		-e 's|^\. /usr/lib/nijika/.*||' "$TOP/package/luci-app-nijika/root/usr/libexec/rpcd/nijika" > "$D/rpcd.sh"
	cat > "$D/env.sh" <<STUB
NIJIKA_RUNDIR='$D/run'
NIJIKA_LIB='$LIB'
vendor_up() { :; }
mib_get() { case "\$1" in LAN_DHCP_POOL_START) echo 192.168.0.2 ;; LAN_DHCP_POOL_END) echo 192.168.0.252 ;; LAN_IP_ADDR) echo 192.168.0.10 ;; esac; }
apply_detached() { echo "apply \$*" >> '$D/calls'; }
apply_enabled() { :; }
rtk() {
	local n; n=\$(cat '$D/num')
	case "\$*" in
		'/bin/flash all') printf '  77 MAC_BASE_DHCP_TBL   16   2   8\n' ;;
		'/bin/flash get MAC_BASE_DHCP_TBL.NUM') echo "MAC_BASE_DHCP_TBL.NUM=\$n" ;;
		'/bin/flash del MAC_BASE_DHCP_TBL') echo \$((n - 1)) > '$D/num'; echo del >> '$D/calls' ;;
		'/bin/flash add MAC_BASE_DHCP_TBL') echo \$((n + 1)) > '$D/num'; echo "NUM=\$((n + 1))" ;;
		'/bin/flash set '*) shift 2; while [ \$# -gt 1 ]; do echo "set \$1=\$2"; echo "\${1#MAC_BASE_DHCP_TBL.}=\$2" >> '$D/calls'; shift 2; done ;;
		'/bin/rtk-apply dhcp-clients') printf '192.168.0.23\ta4:83:e7:10:20:30\t85123\tlaptop\n192.168.0.42\t3c:22:fb:40:50:60\t4294967295\t\n' ;;
	esac
}
STUB
	mb() { # leases JSON -> reply|table writes (one line)
		echo 2 > "$D/num"; : > "$D/calls"
		QEMU_LD_PREFIX="$R" PATH="$R/usr/bin:$PATH" qemu-aarch64-static -L "$R" "$R/bin/busybox" sh -c \
			". '$D/rpcd.sh'; . '$D/env.sh'; m_macbase_set '{\"leases\":[$1]$2}'" 2>/dev/null | tr -d '\n'
		printf '|'
		tr '\n' ';' < "$D/calls"
	}
	# the Device Role and the phone lines, with the methods stubbed around them
	cat > "$D/role.sh" <<STUB
NIJIKA_FXS_PORTS=\${FXS:-2}
BR=0; HB=0; MAP=\${MAP:-1}
bridge_on() { [ \$BR = 1 ]; }
hb_on() { [ \$HB = 1 ]; }
hb_section() { :; }
uci() { :; }
bridge_enable() { BR_AREAS=wan:0; BR_ERR=broken; [ -z "\$FAIL" ] && BR=1; }
bridge_disable() { BR=0; }
halfbridge_enable() { BR_AREAS=wan:0; BR_ERR=broken; [ -z "\$FAIL" ] && HB=1; }
halfbridge_disable() { HB=0; }
mib_get() { [ "\$1" = MAP_CONTROLLER ] && echo \$MAP; [ "\$1" = DHCP_MODE ] && echo 3; }
mib_set() { [ "\$1" = DHCP_MODE ] && echo "\$1=\$2" >> '$D/calls'; :; }
mib_commit() { echo commit >> '$D/calls'; }
apply_run() { echo "apply \$*" >> '$D/calls'; }
rtk_apply() { echo "rtk-apply \$*" >> '$D/calls'; }
role_reboot() { echo reboot >> '$D/calls'; }
sleep() { :; }
rtk() { echo "voip \$*" >> '$D/calls'; }
STUB
	role() { # CODE [VAR=VALUE...] -> reply|calls (one line)
		local code="$1"; shift
		: > "$D/calls"
		env "$@" QEMU_LD_PREFIX="$R" PATH="$R/usr/bin:$PATH" qemu-aarch64-static -L "$R" "$R/bin/busybox" sh -c \
			". '$D/rpcd.sh'; . '$D/env.sh'; . '$D/role.sh'; $code; wait" 2>/dev/null | tr -d '\n'
		printf '|'
		tr '\n' ';' < "$D/calls"
	}
	local rb='{ "ok": true, "rebooting": true }|commit;reboot;'
	check "role: Bridge Mode and PPPoE Half-Bridge are committed, then reboot, nothing applied live" sh -c "
		[ '$(role "m_bridge_set '{\"enabled\":true}'")' = '$rb' ] && [ '$(role "m_halfbridge_set '{\"enabled\":true}'")' = '$rb' ]"
	check "role: back to Router reboots, the role it has already does not" sh -c "
		[ '$(role "HB=1; m_halfbridge_set '{\"enabled\":false}'")' = '$rb' ] &&
		[ '$(role "BR=1; m_bridge_set '{\"enabled\":false}'")' = '$rb' ] &&
		[ '$(role "BR=1; m_bridge_set '{\"enabled\":true}'")' = '{ \"ok\": true }|commit;' ]"
	check "role: a failed write gives the error and applies the old values, no reboot" sh -c "
		echo '$(role "m_halfbridge_set '{\"enabled\":true}'" FAIL=1)' | grep -q 'broken.*|commit;apply wan:0;\$' &&
		echo '$(role "m_bridge_set '{\"enabled\":true}'" FAIL=1)' | grep -q 'broken.*|commit;apply wan:0;'"
	check "role: Mesh Node set or left writes the configuration and reboots; controller to disabled does not" sh -c "
		[ '$(role "m_easymesh_set '{\"role\":\"agent\"}'")' = '{ \"ok\": true, \"rebooting\": true }|rtk-apply easymesh agent controller 0 norestart;commit;reboot;' ] &&
		[ '$(role "m_easymesh_set '{\"role\":\"controller\"}'" MAP=2)' = '{ \"ok\": true, \"rebooting\": true }|DHCP_MODE=2;rtk-apply easymesh controller agent 0 norestart;commit;reboot;' ] &&
		echo '$(role "m_easymesh_set '{\"role\":\"disabled\"}'")' | grep -q 'applied.*|rtk-apply easymesh disabled controller 0;\$'"
	check "phone ports: two lines on the A1, one on the B1, the second line refused there" sh -c "
		[ \"\$(echo '$(role m_voip_get FXS=2)' | cut -d'|' -f1 | grep -o '\"line\"' | wc -l)\" = 2 ] &&
		[ \"\$(echo '$(role m_voip_get FXS=1)' | cut -d'|' -f1 | grep -o '\"line\"' | wc -l)\" = 1 ] &&
		echo '$(role "m_voip_set '{\"values\":[[\"number\",\"1\",1,0]]}'" FXS=1)' | grep -q 'ok\": 0.*number.*|\$' &&
		grep -qx DEVICE_FXS_PORTS=2 '$TOP/devices/dpn-fx3060v-a1/device.conf' &&
		grep -qx DEVICE_FXS_PORTS=1 '$TOP/devices/dpn-fx3060v-b1/device.conf' &&
		grep -q 'NIJIKA_FXS_PORTS=.\${DEVICE_FXS_PORTS' '$TOP/scripts/build-rootfs.sh'"
	check "macbase_set: table replaced, MAC as 12 hex digits, InstanceNum kept / highest + 1, DHCP restart" is \
		"$(mb '{"enable":1,"mac":"00d059c61243","ip":"192.168.0.100","inst":3},{"enable":0,"mac":"A4:83:E7:10:20:30","ip":"192.168.0.23","inst":0}')" \
		'{ "ok": 2, "applied": [ "dhcp" ], "reboot_required": false }|del;del;0.macAddr=00d059c61243;0.ipAddr=192.168.0.100;0.Enabled=1;0.InstanceNum=3;1.macAddr=a483e7102030;1.ipAddr=192.168.0.23;1.Enabled=0;1.InstanceNum=4;apply dhcp;'
	check "macbase_set: an address outside the DHCP pool is refused (stock message), nothing written" is \
		"$(mb '{"enable":1,"mac":"00d059c61243","ip":"192.168.1.5"}')" \
		'{ "error": "entry 1: Invalid IP Address. It should be in IP pool range." }|'
	check "macbase_set: the LAN address is refused (stock message)" is \
		"$(mb '{"enable":1,"mac":"00d059c61243","ip":"192.168.0.10"}')" \
		'{ "error": "entry 1: The static IP settings and lan IP is the same!" }|'
	check "macbase_set: multicast, zero and malformed MAC addresses are refused" is \
		"$(mb '{"mac":"01d059c61243","ip":"192.168.0.9"}')$(mb '{"mac":"00:00:00:00:00:00","ip":"192.168.0.9"}')$(mb '{"mac":"00d059c612","ip":"192.168.0.9"}')" \
		'{ "error": "entry 1: Invalid MAC address." }|{ "error": "entry 1: Invalid MAC address." }|{ "error": "entry 1: Invalid MAC address." }|'
	check "macbase_set: a MAC address or IP address twice is refused (stock message)" is \
		"$(mb '{"mac":"00d059c61243","ip":"192.168.0.9"},{"mac":"00d059c61244","ip":"192.168.0.9"}')$(mb '{"mac":"00d059c61243","ip":"192.168.0.9"},{"mac":"00:D0:59:C6:12:43","ip":"192.168.0.8"}')" \
		'{ "error": "entry 2: This static ip configuration already exists!" }|{ "error": "entry 2: This static ip configuration already exists!" }|'
	check "macbase_set: more entries than the stock table holds are refused" is \
		"$(mb "$(for i in 1 2 3 4 5 6 7 8 9; do printf '{"mac":"00d059c6120%d","ip":"192.168.0.10%d"},' $i $i; done | sed 's/,$//')")" \
		'{ "error": "the stock table holds 8 entries" }|'
	check "macbase_set: no entries empties the table" is "$(mb '')" \
		'{ "ok": 0, "applied": [ "dhcp" ], "reboot_required": false }|del;del;apply dhcp;'
	check "macbase_set: apply false writes the table without a DHCP restart (the LAN save restarts it)" is \
		"$(mb '{"enable":1,"mac":"00d059c61243","ip":"192.168.0.100","inst":1}' ',"apply":false')" \
		'{ "ok": 1, "applied": [ ], "reboot_required": false }|del;del;0.macAddr=00d059c61243;0.ipAddr=192.168.0.100;0.Enabled=1;0.InstanceNum=1;'
	check "dhcp_clients: the stock Active DHCP Clients as JSON (an empty host name kept)" is \
		"$(QEMU_LD_PREFIX="$R" PATH="$R/usr/bin:$PATH" qemu-aarch64-static -L "$R" "$R/bin/busybox" sh -c \
			". '$D/rpcd.sh'; . '$D/env.sh'; m_dhcp_clients" 2>/dev/null | tr -d '\n\t')" \
		'{ "clients": [ { "ipaddr": "192.168.0.23", "macaddr": "a4:83:e7:10:20:30", "expires": "85123", "hostname": "laptop" }, { "ipaddr": "192.168.0.42", "macaddr": "3c:22:fb:40:50:60", "expires": "4294967295", "hostname": "" } ] }'
}

# ------------------------------------- EasyMesh role pinned (easymesh-pin)

# The D-Link/TM role "auto" turns the unit into a mesh node when the WPS
# button is pressed without fibre (LAN DHCP client, no DHCP server): the
# gateway keeps controller/disabled, an earlier agent's DHCP client mode is
# undone. A satellite pins agent (nijika.vendor.easymesh agent).
t_easymesh() {
	echo "easymesh (role pinned: the gateway never turns into a mesh node)"
	local D="$W/em"
	mkdir -p "$D"
	{
		echo "config_load() { :; }"
		echo "config_get() { local v; v=\$(cat '$D/want'); [ -n \"\$v\" ] || v=\$4; eval \"\$1=\\\$v\"; }"
		echo "vendor_up() { :; }"
		echo "mib_get() { sed -n \"s/^\$1=//p\" '$D/mib'; }"
		echo "easymesh_backhaul() { sed -n 's/^BACKHAUL=//p' '$D/mib'; }"
		echo "mib_set() { echo \"set \$1 \$2\" >> '$D/calls'; }"
		echo "rtk_apply() { echo \"rtk-apply \$*\" >> '$D/calls'; }"
		echo "apply_after() { echo \"apply \$*\" >> '$D/calls'; }"
		echo "logger() { :; }"
	} > "$D/env.sh"
	sed '/^\. /d' "$TOP/package/rtk-vendor/files/usr/libexec/rtk/easymesh-pin" > "$D/pin"
	pin() { # setting MAP_CONTROLLER DHCP_MODE [boot] [backhaul] -> calls, one line
		printf '%s' "$1" > "$D/want"
		printf 'MAP_CONTROLLER=%s\nDHCP_MODE=%s\nBACKHAUL=%s\n' "$2" "$3" "$5" > "$D/mib"
		: > "$D/calls"
		"$BB" sh -c ". '$D/env.sh'; set -- $4; . '$D/pin'"
		tr '\n' ';' < "$D/calls"
	}
	check "boot, stock auto: controller before the WiFi starts" \
		sh -c "[ \"$(pin controller 3 2 boot)\" = 'rtk-apply easymesh controller auto 0 norestart;' ]"
	check "boot after a WPS press without fibre (agent): controller, DHCP server again" \
		sh -c "[ \"$(pin controller 2 3 boot)\" = 'rtk-apply easymesh controller agent 0 norestart;set DHCP_MODE 2;' ]"
	check "runtime: WiFi restart and the LAN applied" \
		sh -c "[ \"$(pin '' 2 3)\" = 'rtk-apply easymesh controller agent 0;set DHCP_MODE 2;apply lan;' ]"
	check "disabled is pinned too, a LAN DHCP client of its own stays" \
		sh -c "[ \"$(pin disabled 1 3 boot)\" = 'rtk-apply easymesh disabled controller 0 norestart;' ]"
	check "nothing to do when the role matches; auto is left to the stock stack" \
		sh -c "[ -z \"$(pin controller 1 2 boot)$(pin auto 2 3 boot)\" ]"
	check "satellite: agent pinned, its LAN DHCP client mode is kept" \
		sh -c "[ \"$(pin agent 3 2 boot)\" = 'rtk-apply easymesh agent auto 0 norestart;' ] &&
			[ -z \"$(pin agent 2 3 boot)\" ]"
	check "backhaul: kept from controller to agent and back, 5 GHz from auto or disabled" \
		sh -c "[ \"$(pin agent 1 2 boot 1)\" = 'rtk-apply easymesh agent controller 1 norestart;' ] &&
			[ \"$(pin controller 2 3 '' 3)\" = 'rtk-apply easymesh controller agent 3;set DHCP_MODE 2;apply lan;' ] &&
			[ \"$(pin controller 3 2 boot 1)\" = 'rtk-apply easymesh controller auto 0 norestart;' ] &&
			[ \"$(pin controller 2 3 boot)\" = 'rtk-apply easymesh controller agent 0 norestart;set DHCP_MODE 2;' ]"
	# easymesh_backhaul (common.sh): the stock page's backhaul_link
	sed -n '/^easymesh_backhaul() {/,/^}/p' "$LIB/common.sh" > "$D/bh.sh"
	bh() { # MIB lines -> easymesh_backhaul
		printf '%s\n' "$@" > "$D/bhmib"
		"$BB" sh -c "mib_get() { sed -n \"s/^\$1=//p\" '$D/bhmib'; }; . '$D/bh.sh'; easymesh_backhaul"
	}
	check "backhaul read back as the stock page: 5 GHz, 2.4 GHz, both (Auto), none" sh -c "
		[ \"$(bh MAP_CONTROLLER=1 WLAN_MBSSIB_TBL.0.multiap_bss_type=32 WLAN_MBSSIB_TBL.1.multiap_bss_type=64 WLAN1_MBSSIB_TBL.1.multiap_bss_type=32)\" = 0 ] &&
		[ \"$(bh MAP_CONTROLLER=1 WLAN_MBSSIB_TBL.1.multiap_bss_type=32 WLAN1_MBSSIB_TBL.1.multiap_bss_type=96)\" = 1 ] &&
		[ \"$(bh MAP_CONTROLLER=1 WLAN_MBSSIB_TBL.1.multiap_bss_type=64 WLAN1_MBSSIB_TBL.1.multiap_bss_type=64)\" = 3 ] &&
		[ -z \"$(bh MAP_CONTROLLER=0 WLAN_MBSSIB_TBL.1.multiap_bss_type=64)\" ]"
	check "backhaul of an agent: the enabled backhaul station (record 5)" sh -c "
		[ \"$(bh MAP_CONTROLLER=2 WLAN1_MBSSIB_TBL.5.multiap_bss_type=128 WLAN1_MBSSIB_TBL.5.wlanDisabled=0 WLAN_MBSSIB_TBL.5.multiap_bss_type=128 WLAN_MBSSIB_TBL.5.wlanDisabled=1)\" = 1 ]"
}

# ------------------------------------------------ Bridge Mode (Device Role)

t_bridge() {
	echo "bridge (Device Role Bridge Mode: PON_0 to LAN1, Router restores)"
	local D="$W/bridge"
	mkdir -p "$D"
	# stubs: the stock configuration in a KEY=VALUE file, uci in a file
	# (option lines KEY=VALUE, list entries KEY+=VALUE), rtk records the
	# rtk-apply calls; $D/fail names a key whose flash set fails
	cat > "$D/env.sh" <<'EOF'
mib_get() { sed -n "s/^$1=//p" "$D/mib" | head -n 1; }
mib_set() {
	[ "$1" = "$(cat "$D/fail" 2>/dev/null)" ] && return 1
	grep -v "^$1=" "$D/mib" > "$D/mib.new"; echo "$1=$2" >> "$D/mib.new"; mv "$D/mib.new" "$D/mib"
	echo "WRITE $1" >> "$D/calls"
}
rtk() { echo "$*" >> "$D/calls"; }
logger() { :; }
uci() {
	[ "$1" = -q ] && shift
	local k v
	case "$1" in
		get)
			k=$2
			v=$(sed -n "s/^$k+=//p" "$D/uci" | tr '\n' ' ')
			[ -n "$v" ] && { echo "${v% }"; return 0; }
			v=$(sed -n "s/^$k=//p" "$D/uci")
			[ "$k" = nijika.vendor.live_apply ] && return 1
			[ -n "$v" ] || return 1
			echo "$v" ;;
		set) k=${2%%=*}; grep -v "^$k=" "$D/uci" > "$D/uci.new"; echo "$2" >> "$D/uci.new"; mv "$D/uci.new" "$D/uci" ;;
		add_list) echo "${2%%=*}+=${2#*=}" >> "$D/uci" ;;
		delete) grep -v "^$2[=+.]" "$D/uci" > "$D/uci.new"; mv "$D/uci.new" "$D/uci" ;;
		commit) ;;
	esac
}
EOF
	sed -i "1i D='$D'" "$D/env.sh"
	printf '%s\n' "ATM_VC_TBL.0.ChannelMode=2" "ATM_VC_TBL.0.BridgeType=2" "ATM_VC_TBL.0.NAPT=1" \
		"ATM_VC_TBL.0.DefaultGW=1" "ATM_VC_TBL.0.itfGroup=16375" "ATM_VC_TBL.0.vlanTagGrp=0" \
		"ATM_VC_TBL.1.ChannelMode=0" "ATM_VC_TBL.1.itfGroup=9" \
		"ATM_VC_TBL.2.ChannelMode=1" "ATM_VC_TBL.2.itfGroup=0" \
		"WLAN_MBSSIB_TBL.0.wlanDisabled=0" "V6_RADVD_ENABLE=1" "DHCPV6_MODE=2" "MAP_CONTROLLER=1" > "$D/router"
	br() { # function [MAP_CONTROLLER] -> "rc areas", the calls in $D/calls
		"$BB" sh -c ". '$D/env.sh'; . '$LIB/apply.sh'; . '$LIB/bridge.sh'; $1; echo \"\$? \$BR_AREAS\""
	}
	cp "$D/router" "$D/mib"; : > "$D/uci"; : > "$D/calls"; rm -f "$D/fail"
	check "on: areas WAN mode, both WAN records, LAN IPv6, WiFi" sh -c "[ \"$(br bridge_enable)\" = '0 wanmode:0 wan:0 wan:1 ipv6lan wlan' ]"
	check "on: PON_0 bridged Ethernet on LAN1 only, no NAT, no default route" sh -c "
		grep -qx ATM_VC_TBL.0.ChannelMode=0 '$D/mib' && grep -qx ATM_VC_TBL.0.BridgeType=0 '$D/mib' &&
		grep -qx ATM_VC_TBL.0.NAPT=0 '$D/mib' && grep -qx ATM_VC_TBL.0.DefaultGW=0 '$D/mib' &&
		grep -qx ATM_VC_TBL.0.itfGroup=1 '$D/mib' && grep -qx ATM_VC_TBL.0.vlanTagGrp=0 '$D/mib'"
	check "on: LAN1 removed from the IPTV connection, LAN4 kept; PON_2 unchanged" sh -c "
		grep -qx ATM_VC_TBL.1.itfGroup=8 '$D/mib' && grep -qx ATM_VC_TBL.2.itfGroup=0 '$D/mib'"
	check "on: WiFi off, RA and DHCPv6 server off, no second radio written" sh -c "
		grep -qx WLAN_MBSSIB_TBL.0.wlanDisabled=1 '$D/mib' && grep -qx V6_RADVD_ENABLE=0 '$D/mib' &&
		grep -qx DHCPV6_MODE=0 '$D/mib' && ! grep -q WLAN1_ '$D/mib'"
	check "on: each WAN record taken down before its first write, once" sh -c "
		[ \"\$(grep -n 'wan-down 0' '$D/calls' | cut -d: -f1)\" -lt \"\$(grep -n 'WRITE ATM_VC_TBL.0' '$D/calls' | head -n 1 | cut -d: -f1)\" ] &&
		[ \"\$(grep -n 'wan-down 1' '$D/calls' | cut -d: -f1)\" -lt \"\$(grep -n 'WRITE ATM_VC_TBL.1' '$D/calls' | cut -d: -f1)\" ] &&
		[ \"\$(grep -c wan-down '$D/calls')\" = 2 ]"
	check "on: enabled, the old values saved, nothing saved twice" sh -c "
		grep -qx nijika.bridge.enabled=1 '$D/uci' && grep -qx nijika.bridge.router+=ATM_VC_TBL.0.itfGroup=16375 '$D/uci' &&
		[ \"\$(grep -c 'router+=' '$D/uci')\" = 9 ]"
	: > "$D/calls"
	check "on again: nothing written" sh -c "[ \"$(br bridge_enable)\" = '0 ' ] && [ ! -s '$D/calls' ]"
	check "Router: the same areas, every value as before Bridge Mode" sh -c "
		[ \"$(br bridge_disable)\" = '0 wanmode:0 wan:0 wan:1 ipv6lan wlan' ] &&
		sort '$D/mib' > '$D/a' && sort '$D/router' > '$D/b' && cmp -s '$D/a' '$D/b'"
	check "Router: disabled, saved values removed" sh -c "
		grep -qx nijika.bridge.enabled=0 '$D/uci' && ! grep -q 'router+=' '$D/uci'"
	cp "$D/router" "$D/mib"; : > "$D/uci"; : > "$D/calls"
	sed -i 's/^MAP_CONTROLLER=1/MAP_CONTROLLER=2/' "$D/mib"
	check "Mesh Node (EasyMesh agent): refused, nothing written" sh -c "
		[ \"$(br bridge_enable)\" = '1 ' ] && ! grep -q WRITE '$D/calls' && [ ! -s '$D/uci' ]"
	cp "$D/router" "$D/mib"; : > "$D/uci"; : > "$D/calls"; echo V6_RADVD_ENABLE > "$D/fail"
	check "a failed write: the written keys back as before, Bridge Mode off" sh -c "
		[ \"$(br bridge_enable | cut -d' ' -f1)\" = 1 ] &&
		sort '$D/mib' > '$D/a' && sort '$D/router' > '$D/b' && cmp -s '$D/a' '$D/b' &&
		! grep -q nijika.bridge '$D/uci'"
	rm -f "$D/fail"
	check "services: Secure DNS, DDNS and WireGuard do not run in Bridge Mode" sh -c "
		grep -q 'br bridge enabled' '$TOP/package/rtk-vendor/files/etc/init.d/nijika-doh' &&
		grep -q 'br bridge enabled' '$TOP/package/rtk-vendor/files/usr/libexec/rtk/doh-apply' &&
		grep -q 'br bridge enabled' '$TOP/package/rtk-vendor/files/etc/init.d/nijika-ddns' &&
		grep -q 'br bridge enabled' '$TOP/package/rtk-vendor/files/etc/init.d/nijika-wireguard'"
}

# ------------------------------------- PPPoE Half-Bridge (Device Role)

# /usr/lib/nijika/halfbridge.sh (subnet check, address pool, the role in
# the stock configuration), the ppp<n> address parser and the ifdown hook
# of /usr/libexec/nijika/halfbridge, and nbdhcpd (DHCP server of LAN1) in a
# network namespace when user namespaces are allowed.
t_halfbridge() {
	echo "halfbridge (PPPoE Half-Bridge: PPPoE address to LAN1, routed subnet, DHCP, IPv6 prefix delegation, Reconfigure)"
	local D="$W/halfbridge" src="$TOP/package/nijika/src" st="$TOP/build/stage"
	local HBX="$TOP/package/nijika/files/usr/libexec/nijika/halfbridge"
	mkdir -p "$D"
	# the stubs of t_bridge: the stock configuration in a KEY=VALUE file,
	# uci in a file, rtk records the rtk-apply calls
	cat > "$D/env.sh" <<'EOF'
mib_get() { sed -n "s/^$1=//p" "$D/mib" | head -n 1; }
mib_set() {
	[ "$1" = "$(cat "$D/fail" 2>/dev/null)" ] && return 1
	grep -v "^$1=" "$D/mib" > "$D/mib.new"; echo "$1=$2" >> "$D/mib.new"; mv "$D/mib.new" "$D/mib"
	echo "WRITE $1" >> "$D/calls"
}
rtk() { echo "$*" >> "$D/calls"; }
logger() { :; }
uci() {
	[ "$1" = -q ] && shift
	local k v
	case "$1" in
		get)
			k=$2
			v=$(sed -n "s/^$k+=//p" "$D/uci" | tr '\n' ' ')
			[ -n "$v" ] && { echo "${v% }"; return 0; }
			v=$(sed -n "s/^$k=//p" "$D/uci")
			[ "$k" = nijika.vendor.live_apply ] && return 1
			[ -n "$v" ] || return 1
			echo "$v" ;;
		set) k=${2%%=*}; grep -v "^$k=" "$D/uci" > "$D/uci.new"; echo "$2" >> "$D/uci.new"; mv "$D/uci.new" "$D/uci" ;;
		add_list) echo "${2%%=*}+=${2#*=}" >> "$D/uci" ;;
		delete) grep -v "^$2[=.]" "$D/uci" | grep -v "^$2+=" > "$D/uci.new"; mv "$D/uci.new" "$D/uci" ;;
		commit) ;;
	esac
}
EOF
	sed -i "1i D='$D'" "$D/env.sh"
	# hb CODE: shell code with the libraries, its output
	cat > "$D/hb" <<EOF
#!/bin/sh
exec '$BB' sh -c ". '$D/env.sh'; . '$LIB/apply.sh'; . '$LIB/bridge.sh'; . '$LIB/halfbridge.sh'; \$1"
EOF
	chmod +x "$D/hb"
	local hb="$D/hb"

	printf '%s\n' LAN_IP_ADDR=192.168.0.1 LAN_SUBNET=255.255.255.0 > "$D/mib"; : > "$D/uci"
	check "subnet: aligned /30, /29 and /24 used" sh -c "
		[ \"\$('$hb' 'for s in 123.0.0.4/30 123.0.0.0/29 203.0.113.0/24; do hb_subnet_check \$s && echo ok; done' | grep -c ok)\" = 3 ]"
	check "subnet: 123.0.0.4/29 not aligned, with the network address" sh -c "
		'$hb' 'hb_subnet_check 123.0.0.4/29; echo \$?: \$HB_SUBNET_ERR' | grep -qx '1: Subnet 123.0.0.4/29 is not aligned: the network address of /29 is 123.0.0.0'"
	check "subnet: /31, /32, /23, no prefix, 3 or 5 octets, 256, leading zero refused" sh -c "
		[ \"\$('$hb' 'for s in 1.2.3.4/31 1.2.3.4/32 1.2.2.0/23 1.2.3.4 1.2.3/24 1.2.3.4.5/30 256.1.1.0/24 01.2.3.0/24; do hb_subnet_check \$s || echo no; done' | grep -c no)\" = 8 ]"
	check "subnet: the LAN of this device refused, private ranges only a warning" sh -c "
		'$hb' 'hb_subnet_check 192.168.0.0/24; echo \$?' | grep -qx 1 &&
		'$hb' 'hb_subnet_check 192.168.0.248/29; echo \$?' | grep -qx 1 &&
		[ \"\$('$hb' 'hb_subnet_check 100.64.0.8/29; echo \$?: \$HB_SUBNET_WARN')\" = '0: Subnet 100.64.0.8/29 is a private or shared address range' ]"
	echo nijika.halfbridge.subnet=123.0.0.4/29 > "$D/uci"
	check "subnet: a set but invalid subnet falls back to the PPPoE address only" sh -c "
		[ \"\$('$hb' 'hb_subnet_get; echo \"[\$HB_SUBNET]\"')\" = '[]' ]"
	echo nijika.halfbridge.subnet=123.0.0.0/29 > "$D/uci"
	check "subnet: a valid set subnet is used" sh -c "
		[ \"\$('$hb' 'hb_subnet_get; echo \"[\$HB_SUBNET]\"')\" = '[123.0.0.0/29]' ]"
	: > "$D/uci"
	check "pool: the PPPoE address, then every address of the subnet, none twice" sh -c "
		[ \"\$('$hb' 'hb_pool 60.50.1.2 123.0.0.4/30' | tr '\n' ' ')\" = '60.50.1.2 123.0.0.4 123.0.0.5 123.0.0.6 123.0.0.7 ' ] &&
		[ \"\$('$hb' 'hb_pool 123.0.0.5 123.0.0.4/30' | tr '\n' ' ')\" = '123.0.0.5 123.0.0.4 123.0.0.6 123.0.0.7 ' ] &&
		[ \"\$('$hb' 'hb_pool 60.50.1.2' | tr '\n' ' ')\" = '60.50.1.2 ' ] &&
		[ \"\$('$hb' 'hb_pool 60.50.1.2 123.0.0.0/24' | wc -l)\" = 257 ]"
	echo nijika.halfbridge.lease_time=1800 > "$D/uci"
	check "lease time: 1800 kept" sh -c "[ \"\$('$hb' hb_lease_time)\" = 1800 ]"
	echo nijika.halfbridge.lease_time=42 > "$D/uci"
	check "lease time: not 300, 600, 1800 or 3600 gives 300" sh -c "[ \"\$('$hb' hb_lease_time)\" = 300 ]"

	: > "$D/uci"
	check "section: enabled 0 when not set, the role kept when set" sh -c "
		'$hb' hb_section && grep -qx nijika.halfbridge.enabled=0 '$D/uci' &&
		echo nijika.halfbridge.enabled=1 > '$D/uci' && '$hb' hb_section &&
		[ \"\$(cat '$D/uci')\" = nijika.halfbridge.enabled=1 ]"
	pyjson "menu: Network > PPPoE Half-Bridge in that role only, the pages without a function not in it" \
		"$TOP/package/luci-app-nijika/root/usr/share/luci/menu.d/luci-app-nijika.json" \
		"{k: v['depends']['uci']['nijika']['halfbridge']['enabled'] for k, v in d.items() if 'halfbridge' in v.get('depends', {}).get('uci', {}).get('nijika', {})} == dict({'admin/network/halfbridge': '1'}, **{'admin/' + p: '0' for p in ('network/wlan', 'network/portfw', 'network/dmz', 'services/upnp', 'services/ddns', 'services/securedns', 'services/wireguard')})"
	check "menu: nijika.halfbridge.enabled shipped, added on upgrade and at boot" sh -c "
		grep -A6 \"^config halfbridge 'halfbridge'\" '$TOP/package/nijika-base/files/etc/config/nijika' | grep -q \"option enabled '0'\" &&
		grep -q \"set nijika.halfbridge.enabled='0'\" '$TOP/package/nijika-base/files/etc/uci-defaults/90-nijika-defaults' &&
		grep -q 'uci set nijika.halfbridge.enabled=0' '$TOP/package/rtk-vendor/files/etc/init.d/nijika-halfbridge'"

	printf '%s\n' "ATM_VC_TBL.0.ChannelMode=2" "ATM_VC_TBL.0.NAPT=1" "ATM_VC_TBL.0.itfGroup=16375" \
		"ATM_VC_TBL.1.ChannelMode=0" "ATM_VC_TBL.1.itfGroup=9" "ATM_VC_TBL.2.ChannelMode=1" "ATM_VC_TBL.2.itfGroup=0" \
		"WLAN_MBSSIB_TBL.0.wlanDisabled=0" "V6_RADVD_ENABLE=1" "DHCPV6_MODE=2" "MAP_CONTROLLER=1" > "$D/router"
	cp "$D/router" "$D/mib"; echo nijika.halfbridge.subnet=123.0.0.0/29 > "$D/uci"; : > "$D/calls"; rm -f "$D/fail"
	check "on: areas both WAN records, LAN IPv6, WiFi; no WAN mode change" sh -c "
		[ \"\$('$hb' 'halfbridge_enable; echo \"\$? \$BR_AREAS\"')\" = '0 wan:0 wan:1 ipv6lan wlan' ]"
	check "on: PON_0 stays PPPoE without NAT, its port mapping kept" sh -c "
		grep -qx ATM_VC_TBL.0.ChannelMode=2 '$D/mib' && grep -qx ATM_VC_TBL.0.NAPT=0 '$D/mib' &&
		grep -qx ATM_VC_TBL.0.itfGroup=16375 '$D/mib'"
	check "on: LAN1 removed from the IPTV connection, WiFi and LAN IPv6 servers off" sh -c "
		grep -qx ATM_VC_TBL.1.itfGroup=8 '$D/mib' && grep -qx ATM_VC_TBL.2.itfGroup=0 '$D/mib' &&
		grep -qx WLAN_MBSSIB_TBL.0.wlanDisabled=1 '$D/mib' && grep -qx V6_RADVD_ENABLE=0 '$D/mib' &&
		grep -qx DHCPV6_MODE=0 '$D/mib' && ! grep -q WLAN1_ '$D/mib'"
	check "on: enabled, old values in nijika.halfbridge.router, settings kept" sh -c "
		grep -qx nijika.halfbridge.enabled=1 '$D/uci' && grep -qx nijika.halfbridge.router+=ATM_VC_TBL.0.NAPT=1 '$D/uci' &&
		[ \"\$(grep -c 'halfbridge.router+=' '$D/uci')\" = 5 ] && grep -qx nijika.halfbridge.subnet=123.0.0.0/29 '$D/uci' &&
		! grep -q nijika.bridge '$D/uci'"
	check "Bridge Mode refused while PPPoE Half-Bridge is set" sh -c "
		[ \"\$('$hb' 'bridge_enable; echo \"\$? \$BR_ERR\"')\" = '1 PPPoE Half-Bridge is set: set the Router role first' ]"
	check "Router: the same areas, every value as before, settings kept" sh -c "
		[ \"\$('$hb' 'halfbridge_disable; echo \"\$? \$BR_AREAS\"')\" = '0 wan:0 wan:1 ipv6lan wlan' ] &&
		sort '$D/mib' > '$D/a' && sort '$D/router' > '$D/b' && cmp -s '$D/a' '$D/b' &&
		grep -qx nijika.halfbridge.enabled=0 '$D/uci' && ! grep -q 'router+=' '$D/uci' &&
		grep -qx nijika.halfbridge.subnet=123.0.0.0/29 '$D/uci'"
	cp "$D/router" "$D/mib"; : > "$D/uci"; : > "$D/calls"
	sed -i 's/^ATM_VC_TBL.0.ChannelMode=2/ATM_VC_TBL.0.ChannelMode=1/' "$D/mib"
	check "PON_0 not PPPoE: refused, nothing written" sh -c "
		[ \"\$('$hb' 'halfbridge_enable; echo \"\$? \$BR_ERR\"')\" = '1 PON_0 is not a PPPoE connection' ] &&
		! grep -q WRITE '$D/calls' && [ ! -s '$D/uci' ]"
	cp "$D/router" "$D/mib"; echo nijika.bridge.enabled=1 > "$D/uci"; : > "$D/calls"
	check "Bridge Mode set: refused, nothing written" sh -c "
		[ \"\$('$hb' 'halfbridge_enable; echo \"\$? \$BR_ERR\"')\" = '1 Bridge Mode is set: set the Router role first' ] &&
		! grep -q WRITE '$D/calls'"
	cp "$D/router" "$D/mib"; echo nijika.halfbridge.lease_time=600 > "$D/uci"; : > "$D/calls"; echo V6_RADVD_ENABLE > "$D/fail"
	check "a failed write: the written keys back as before, role off, settings kept" sh -c "
		[ \"\$('$hb' 'halfbridge_enable; echo \$?')\" = 1 ] &&
		sort '$D/mib' > '$D/a' && sort '$D/router' > '$D/b' && cmp -s '$D/a' '$D/b' &&
		grep -qx nijika.halfbridge.enabled=0 '$D/uci' && ! grep -q 'router+=' '$D/uci' &&
		grep -qx nijika.halfbridge.lease_time=600 '$D/uci'"
	rm -f "$D/fail"

	# the runtime: ppp<n> addresses as `ip -o` prints them, the ifdown hook
	mkdir -p "$D/sys/class/net/ppp0" "$D/rtk/var/ppp"
	{
		echo "HB_ADDR=198.51.100.1 RTK='$D/rtk' HOOK_TAG='# nijika-halfbridge' EVENT='$D/rtk/var/nijika/halfbridge.event'"
		sed -n '/^hb_ip2int() {/,/^}/p' "$LIB/halfbridge.sh"
		sed -n '/^ppp_read() {/,/^}/p;/^hook() {/,/^}/p;/^unhook() {/,/^}/p' "$HBX" |
			sed "s#/sys/class/net/#$D/sys/class/net/#"
		echo "ip() { cat '$D/ipaddr'; }"
	} > "$D/rt.sh"
	cat > "$D/rt" <<EOF
#!/bin/sh
exec '$BB' sh -c ". '$D/rt.sh'; PPP=ppp0; \$1"
EOF
	chmod +x "$D/rt"
	printf '%s\n' '9: ppp0    inet 60.50.1.2 peer 10.0.0.1/32 scope global ppp0\       valid_lft forever preferred_lft forever' > "$D/ipaddr"
	check "ppp: the PPPoE address and the ISP gateway read" sh -c "
		[ \"\$('$D/rt' 'ppp_read; echo \"\$PUB \$PGW [\$DUM]\"')\" = '60.50.1.2 10.0.0.1 []' ]"
	printf '%s\n' '9: ppp0    inet 198.51.100.1 peer 10.0.0.1/32 scope global ppp0\       valid_lft forever preferred_lft forever' \
		'9: ppp0    inet 60.50.9.9 peer 10.0.0.2/32 scope global secondary ppp0\       valid_lft forever' > "$D/ipaddr"
	check "ppp: 198.51.100.1 recognised, a new PPPoE address next to it" sh -c "
		[ \"\$('$D/rt' 'ppp_read; echo \"\$PUB \$PGW \$DUM \$DGW\"')\" = '60.50.9.9 10.0.0.2 1 10.0.0.1' ]"
	printf '#!/bin/sh\n\necho stock\n' > "$D/rtk/var/ppp/ifdown_ppp0"
	check "hook: one line after the shebang of the stock ifdown script, once; removed again" sh -c "
		'$D/rt' 'hook; hook' &&
		[ \"\$(sed -n 2p '$D/rtk/var/ppp/ifdown_ppp0')\" = 'echo down > /var/nijika/halfbridge.event # nijika-halfbridge' ] &&
		[ \"\$(grep -c nijika-halfbridge '$D/rtk/var/ppp/ifdown_ppp0')\" = 1 ] && grep -q '^echo stock' '$D/rtk/var/ppp/ifdown_ppp0' &&
		'$D/rt' unhook && ! grep -q nijika-halfbridge '$D/rtk/var/ppp/ifdown_ppp0'"
	rm -f "$D/rtk/var/ppp/ifdown_ppp0"
	check "hook: an ifdown script of its own when the stock stack has none" sh -c "
		'$D/rt' hook && head -n 1 '$D/rtk/var/ppp/ifdown_ppp0' | grep -qx '#!/bin/sh' &&
		[ -x '$D/rtk/var/ppp/ifdown_ppp0' ]"

	# the address swap on a real interface: 198.51.100.1 is a secondary address of
	# the PPPoE address (same peer) and stays when the PPPoE address goes
	if command -v ip >/dev/null && unshare -rnm true 2>/dev/null; then
		{
			echo "HB_ADDR=198.51.100.1 RULE_PREF=27000"
			sed -n '/^hb_ip2int() {/,/^}/p' "$LIB/halfbridge.sh"
			sed -n '/^sysctl_set() {/,/^}/p;/^ppp_read() {/,/^}/p;/^ppp_swap() {/,/^}/p' "$HBX"
			sed -n '/^rule_set() {/,/^}/p;/^rule_del() {/,/^}/p;/^lan_routes() {/,/^}/p;/^lan_unroute() {/,/^}/p' "$HBX"
		} > "$D/swap.sh"
		unshare -rnm "$BB" sh -c "
			mount -t sysfs sysfs /sys && ip link add ppp0 type dummy && ip link set ppp0 up &&
			ip addr add 60.50.1.2 peer 10.0.0.1 dev ppp0 && ip route add default dev ppp0 &&
			. '$D/swap.sh' && PPP=ppp0 && ppp_read && ppp_swap \"\$PUB\" \"\$PGW\"
			ip -4 -o addr show dev ppp0 | awk '{print \$4, \$6}' > '$D/swap1'
			ip -4 route show default > '$D/swap2'
			ip link add lan1 type dummy && ip link set lan1 up &&
			ip rule add from 198.51.100.1 lookup 512 pref 29000 && ip route add default dev ppp0 table 512 &&
			PORT=lan1 WANIP=60.50.1.2 SUBNET=123.0.0.0/29 && lan_routes && lan_routes &&
			{ ip rule show | grep '^27000:' > '$D/rule1'; } && ip route get 60.50.1.2 from 198.51.100.1 > '$D/rule2' &&
			ip route get 123.0.0.5 from 198.51.100.1 >> '$D/rule2' && lan_unroute && { ip rule show | grep '^27000:' > '$D/rule3'; }" >/dev/null 2>&1
		check "ppp: the PPPoE address replaced by 198.51.100.1 with the ISP gateway as peer, default route kept" sh -c "
			[ \"\$(cat '$D/swap1')\" = '198.51.100.1 10.0.0.1/32' ] && grep -q 'default dev ppp0' '$D/swap2'"
		check "rules: the addresses of LAN1 by the main table ahead of the stock source rule, once; removed again" sh -c "
			[ \"\$(grep -c 'lookup main' '$D/rule1')\" = 2 ] && grep -q 'to 60.50.1.2 lookup main' '$D/rule1' &&
			grep -q 'to 123.0.0.0/29 lookup main' '$D/rule1' && [ \"\$(grep -c 'dev lan1' '$D/rule2')\" = 2 ] &&
			[ ! -s '$D/rule3' ]"
	else
		skp "ppp address swap" "no ip or user namespaces"
	fi

	# LAN1 at boot: the bridge port eth0.2.0 appears after eth0.2
	{
		echo "NIJIKA_LAN_PORTS='eth0.2=LAN1 eth0.3=LAN2'"
		sed -n '/^lan1_dev() {/,/^}/p;/^lan1_br() {/,/^}/p;/^lan1_if() {/,/^}/p' "$HBX" | sed "s#/sys/class/net/#$D/lan1/#g"
		echo "PORT='' n=0; sleep() { [ \$n = 3 ] && mkdir -p '$D/lan1/br0/brif/eth0.2.0'; :; }"
		sed -n '/^	if \[ -z "\$PORT" \] && lan1_dev/,/^	fi/p' "$HBX"
		echo 'echo "$PORT $n"'
	} > "$D/lan1.sh"
	rm -rf "$D/lan1"; mkdir -p "$D/lan1/br0/brif/eth0.3.0" "$D/lan1/eth0.2"
	check "LAN1 at boot: waits for the bridge port of the stock stack, not the device under it" sh -c "
		[ \"\$('$BB' sh '$D/lan1.sh')\" = 'eth0.2.0 0' ]"
	rm -rf "$D/lan1/br0/brif/eth0.2.0"
	sed -i 's/\[ \$n = 3 \]/false/' "$D/lan1.sh"
	check "LAN1 at boot: not in br0 after 60 s gives the device" sh -c "
		[ \"\$('$BB' sh '$D/lan1.sh')\" = 'eth0.2 0' ]"

	check "services: Secure DNS, DDNS and WireGuard do not run in PPPoE Half-Bridge" sh -c "
		grep -q 'hb halfbridge enabled' '$TOP/package/rtk-vendor/files/etc/init.d/nijika-doh' &&
		grep -q 'hb halfbridge enabled' '$TOP/package/rtk-vendor/files/usr/libexec/rtk/doh-apply' &&
		grep -q 'hb halfbridge enabled' '$TOP/package/rtk-vendor/files/etc/init.d/nijika-ddns' &&
		grep -q 'hb halfbridge enabled' '$TOP/package/rtk-vendor/files/etc/init.d/nijika-wireguard'"
	check "service enabled at build, nbdhcpd built" sh -c "
		grep -q '^for svc in .* nijika-halfbridge[ ;]' '$TOP/scripts/assemble.sh' &&
		grep -q 'nbdhcpd.c' '$TOP/scripts/build-helpers.sh' && [ \"\$(grep -c 'nbreconf\.c' '$TOP/scripts/build-helpers.sh')\" -ge 4 ]"

	# nbdhcpd
	if command -v gcc >/dev/null; then
		gcc -std=gnu11 -O2 -Wall -Wextra -Werror -I"$src" -o "$W/nbdhcpd" "$src/nbdhcpd.c" "$src/nbreconf.c" 2>"$W/gcc.err" &&
			ok "nbdhcpd compiles (-Wall -Wextra -Werror)" || bad "nbdhcpd compiles" "$(cat "$W/gcc.err")"
	else
		skp "nbdhcpd" "no gcc"
	fi
	if [ -x "$W/nbdhcpd" ] && [ -n "$PY" ] && command -v ip >/dev/null && unshare -rn true 2>/dev/null; then
		cat > "$D/dhcpc.py" <<'EOF'
# a DHCP client on raw frames (DISCOVER, REQUEST): one line
# "ACK|NAK <address> <mask> <router> <opt 121 hex> <lease> <mtu> <dns>" or TIMEOUT
import random, socket, struct, sys
ifc, mac, host = sys.argv[1], bytes.fromhex(sys.argv[2].replace(':', '')), sys.argv[3].encode()
tx = socket.socket(socket.AF_PACKET, socket.SOCK_RAW); tx.bind((ifc, 0))
rx = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
rx.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
rx.setsockopt(socket.SOL_SOCKET, socket.SO_BINDTODEVICE, ifc.encode())
rx.bind(('0.0.0.0', 68)); rx.settimeout(1.5)
def csum(b):
    s = sum(struct.unpack('!%dH' % (len(b) // 2), b)); s = (s >> 16) + (s & 0xffff); s += s >> 16
    return ~s & 0xffff
def send(t, xid, opts):
    d = struct.pack('!BBBBIHHIIII', 1, 1, 6, 0, xid, 0, 0x8000, 0, 0, 0, 0) + mac + b'\0' * 202
    d += struct.pack('!I', 0x63825363) + bytes([53, 1, t, 12, len(host)]) + host + opts + b'\xff'
    d += b'\0' * max(0, 300 - len(d))
    u = struct.pack('!HHHH', 68, 67, 8 + len(d), 0) + d
    ip = struct.pack('!BBHHHBBH4s4s', 0x45, 0, 20 + len(u), 0, 0, 64, 17, 0, b'\0' * 4, b'\xff' * 4)
    tx.send(b'\xff' * 6 + mac + b'\x08\x00' + ip[:10] + struct.pack('!H', csum(ip)) + ip[12:] + u)
def recv(xid):
    while True:
        b = rx.recv(2000)
        if struct.unpack('!I', b[4:8])[0] != xid: continue
        o, opts = 240, {}
        while o < len(b) and b[o] != 255:
            if b[o] == 0: o += 1; continue
            opts[b[o]] = b[o + 2:o + 2 + b[o + 1]]; o += 2 + b[o + 1]
        return socket.inet_ntoa(b[16:20]), opts
xid = random.randrange(1 << 30)
try:
    send(1, xid, b''); y, o = recv(xid)
    send(3, xid, bytes([50, 4]) + socket.inet_aton(y) + bytes([54, 4]) + o[54]); y, o = recv(xid)
    ip = lambda k: socket.inet_ntoa(o[k][:4]) if k in o else '-'
    print({5: 'ACK', 6: 'NAK'}[o[53][0]], y, ip(1), ip(3), o[121].hex() if 121 in o else '-',
          struct.unpack('!I', o[51])[0] if 51 in o else '-', struct.unpack('!H', o[26])[0] if 26 in o else '-', ip(6))
except socket.timeout:
    print('TIMEOUT')
EOF
		# one namespace: the client side accepts the server address as source
		unshare -rn sh -c "
			ip link add lan1 type veth peer name rtr && ip link set lo up && ip link set lan1 up && ip link set rtr up &&
			ip addr add 198.51.100.1/32 dev lan1 &&
			for k in rtr all; do echo 1 > /proc/sys/net/ipv4/conf/\$k/accept_local; echo 0 > /proc/sys/net/ipv4/conf/\$k/rp_filter; done
			cd '$D'
			'$W/nbdhcpd' -i lan1 -s 198.51.100.1 -a 60.50.1.2 -t 300 -d 1.1.1.1 -m 1492 -l '$D/l1' & P=\$!; sleep 0.3
			'$PY' -I dhcpc.py rtr 02:00:00:00:00:0a ra > s1; '$PY' -I dhcpc.py rtr 02:00:00:00:00:0b rb >> s1
			kill \$P; wait \$P
			'$W/nbdhcpd' -i lan1 -s 198.51.100.1 -a 60.50.1.2 -a 123.0.0.4 -a 123.0.0.5 -t 600 -l '$D/l2' -p '$D/p2' -P & P=\$!; sleep 0.3
			for m in 0a 0b 0a 0c 0d; do '$PY' -I dhcpc.py rtr 02:00:00:00:00:\$m r\$m >> s2; done
			kill \$P; wait \$P
			'$W/nbdhcpd' -i lan1 -s 198.51.100.1 -a 60.50.1.2 -a 123.0.0.4 -a 123.0.0.5 -t 600 -l '$D/l2' -p '$D/p2' -P & P=\$!; sleep 0.3
			'$PY' -I dhcpc.py rtr 02:00:00:00:00:0c rc > s3; '$PY' -I dhcpc.py rtr 02:00:00:00:00:0d rd >> s3
			kill \$P; wait \$P" >/dev/null 2>&1
		check "DHCP: the PPPoE address as /32, gateway 198.51.100.1, option 121, MTU, DNS" sh -c "
			[ \"\$(sed -n 1p '$D/s1')\" = 'ACK 60.50.1.2 255.255.255.255 198.51.100.1 20c63364010000000000c6336401 300 1492 1.1.1.1' ]"
		check "DHCP: one address, a second router waits for the lease of the first" sh -c "
			[ \"\$(sed -n 2p '$D/s1')\" = TIMEOUT ]"
		check "DHCP subnet: each router its own address, the same again, none when all are taken" sh -c "
			[ \"\$(cut -d' ' -f1,2 '$D/s2' | tr '\n' ',')\" = 'ACK 60.50.1.2,ACK 123.0.0.4,ACK 60.50.1.2,ACK 123.0.0.5,TIMEOUT,' ]"
		check "DHCP subnet: static leases in the pin file, leases with host names" sh -c "
			[ \"\$(tr '\n' ',' < '$D/p2')\" = '02:00:00:00:00:0a 60.50.1.2,02:00:00:00:00:0b 123.0.0.4,02:00:00:00:00:0c 123.0.0.5,' ] &&
			grep -q ' 02:00:00:00:00:0b 123.0.0.4 1 r0b\$' '$D/l2'"
		check "DHCP subnet: a restart keeps the static leases" sh -c "
			[ \"\$(cut -d' ' -f1,2 '$D/s3' | tr '\n' ',')\" = 'ACK 123.0.0.5,TIMEOUT,' ]"
	else
		skp "DHCP exchange on veth ports" "no gcc, python3, ip or user namespaces"
	fi
	# IPv6: the delegated prefix in the lease file of the stock DHCPv6 client
	# (the last lease6 block), the length per router, the DNS servers
	mkdir -p "$D/rtk/var/run"
	cat > "$D/rtk/var/run/dhcpcV6.leases.ppp0" <<'EOF'
default-duid "\000\003\000\001@\206\313v~E";
lease6 {
  interface "ppp0";
  ia-pd cb:76:7e:45 {
    starts 1700000000;
    renew 129600;
    iaprefix 2001:db8:aa::/60 {
      starts 1700000000;
      preferred-life 233280;
      max-life 259200;
    }
  }
}
lease6 {
  interface "ppp0";
  ia-pd cb:76:7e:45 {
    starts 1800000000;
    renew 1800;
    iaprefix 2001:db8:bb00::/56 {
      starts 1800000100;
      preferred-life 3600;
      max-life 7200;
    }
  }
  option dhcp6.name-servers 2001:db8::53,2001:db8::54;
}
EOF
	{
		echo "RTK='$D/rtk' PPP=ppp0"
		echo "uci() { [ \"\$3\" = nijika.halfbridge.dns ] && cat '$D/dns6' 2>/dev/null; }"
		sed -n '/^v6_lease() {/,/^}/p;/^v6_dlen() {/,/^}/p;/^v6_dns() {/,/^}/p' "$HBX"
	} > "$D/v6.sh"
	check "IPv6: the prefix of the last lease of the stock DHCPv6 client, its lifetimes, its DNS servers" sh -c "
		[ \"\$('$BB' sh -c \". '$D/v6.sh'; v6_lease\")\" = '2001:db8:bb00::/56 1800003700 1800007300 2001:db8::53,2001:db8::54' ]"
	check "IPv6: the whole prefix to one router; with a routed subnet one part per address (at most 16, at most /64)" sh -c "
		[ \"\$('$BB' sh -c \". '$D/v6.sh'; SUBNET= POOL=1.2.3.4; v6_dlen 56; SUBNET=x POOL='1 2 3 4 5'; v6_dlen 56;
			POOL='1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18'; v6_dlen 60; v6_dlen 62; v6_dlen 64\" | tr '\n' ' ')\" = '56 59 64 64 64 ' ]"
	echo '1.1.1.1 2001:db8::99 bad:dns:x' > "$D/dns6"
	check "IPv6: DNS servers from the settings first, else from the lease" sh -c "
		[ \"\$('$BB' sh -c \". '$D/v6.sh'; v6_dns 2001:db8::53,2001:db8::54\" | tr '\n' ' ')\" = '2001:db8::99 ' ] &&
		rm -f '$D/dns6' &&
		[ \"\$('$BB' sh -c \". '$D/v6.sh'; v6_dns 2001:db8::53,2001:db8::54; v6_dns -\" | tr '\n' ' ')\" = '2001:db8::53 2001:db8::54 ' ]"

	# v6_sync: the DHCPv6 server started once, a renewal (new ends of the
	# lifetimes) by SIGHUP, a new prefix by a restart
	mkdir -p "$D/sync6"
	cat > "$D/fake6" <<EOF
#!/bin/sh
echo start >> '$D/calls6'
echo "\$*" > '$D/args6'
touch '$D/running'
EOF
	chmod +x "$D/fake6"
	{
		echo "HB_LL=fe80::1 PORT=lan1 PPP=ppp0 SUBNET= P6= LEASES6='$D/sync6/leases6' LIFE6='$D/sync6/lifetimes6'"
		echo "PINS6='$D/sync6/pins6' PIDF6='$D/sync6/pid6' NBDHCP6D='$D/fake6' DHCP6SIG="
		echo "hb_ipv6_on() { :; }; v6_lease() { cat '$D/lease6'; }; v6_prepare() { :; }; v6_dlen() { echo 60; }"
		echo "v6_dns() { :; }; state_save() { :; }; hb_lease_time() { echo 300; }; log() { :; }"
		echo "pid_of() { [ -f '$D/running' ] && echo 4242; }; kill() { echo \"kill \$*\" >> '$D/calls6'; }"
		echo "dhcp6_stop() { echo stop >> '$D/calls6'; rm -f '$D/running'; DHCP6SIG=; }"
		sed -n '/^v6_sync() {/,/^}/p' "$HBX"
	} > "$D/sync6.run"
	: > "$D/calls6"
	"$BB" sh -c ". '$D/sync6.run'
		echo '2001:db8:aa::/60 2000000600 2000001200 -' > '$D/lease6'; v6_sync; wait
		v6_sync; wait
		echo '2001:db8:aa::/60 2000003700 2000007300 -' > '$D/lease6'; v6_sync; wait
		echo '2001:db8:bb::/60 2000003700 2000007300 -' > '$D/lease6'; v6_sync; wait" >/dev/null 2>&1
	check "IPv6: a renewal of the ISP lease reaches the running DHCPv6 server by SIGHUP; a new prefix restarts it" sh -c "
		[ \"\$(tr '\n' ',' < '$D/calls6')\" = 'stop,start,kill -HUP 4242,stop,start,' ] && [ \"\$(cat '$D/sync6/lifetimes6')\" = '2000003700 2000007300' ] &&
		grep -q -- '-u $D/sync6/lifetimes6 ' '$D/args6' && ! grep -q -- ' -V \| -R ' '$D/args6'"

	# nbdhcp6d
	if command -v gcc >/dev/null; then
		gcc -std=gnu11 -O2 -Wall -Wextra -Werror -I"$src" -o "$W/nbdhcp6d" "$src/nbdhcp6d.c" "$src/nbreconf.c" 2>"$W/gcc6.err" &&
			ok "nbdhcp6d compiles (-Wall -Wextra -Werror)" || bad "nbdhcp6d compiles" "$(cat "$W/gcc6.err")"
	else
		skp "nbdhcp6d" "no gcc"
	fi
	if [ -x "$W/nbdhcp6d" ] && [ -n "$PY" ] && command -v ip >/dev/null && unshare -rnm true 2>/dev/null; then
		cat > "$D/dhcp6c.py" <<'EOF'
# a DHCPv6 prefix delegation client: one line per exchange
# dhcp6c.py <ifname> <DUID hex> solicit|rapid|renew <prefix/len>|release
#   "ADVERTISE|REPLY T1=<s> T2=<s> <prefix/len> <preferred> <valid>[,...]|status=<n> ..." or TIMEOUT;
#   solicit also asks for an address (IA_NA): "na=<address>|status=<n>"
import random, socket, struct, sys
ifc, duid, mode = sys.argv[1], bytes.fromhex(sys.argv[2]), sys.argv[3]
idx = socket.if_nametoindex(ifc)
s = socket.socket(socket.AF_INET6, socket.SOCK_DGRAM)
s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.setsockopt(socket.SOL_SOCKET, socket.SO_BINDTODEVICE, ifc.encode())
s.bind(('::', 546)); s.settimeout(1.5)
def opt(c, d): return struct.pack('!HH', c, len(d)) + d
def ia_pd(pfx=None):
    d = struct.pack('!III', 1, 0, 0)
    if pfx:
        a, l = pfx.split('/')
        d += opt(26, struct.pack('!IIB', 0, 0, int(l)) + socket.inet_pton(socket.AF_INET6, a))
    return opt(25, d)
def parse(b, o=4):
    r = {}
    while o + 4 <= len(b):
        c, l = struct.unpack('!HH', b[o:o + 4]); r.setdefault(c, []).append(b[o + 4:o + 4 + l]); o += 4 + l
    return r
def send(t, opts):
    xid = random.randrange(1 << 24).to_bytes(3, 'big')
    s.sendto(bytes([t]) + xid + opt(1, duid) + opts, ('ff02::1:2', 547, 0, idx))
    while True:
        b, a = s.recvfrom(2000)
        if b[1:4] == xid: return b[0], parse(b)
def iapd(o):
    if 25 not in o: return 'no-ia-pd', None
    d = o[25][0]; t1, t2 = struct.unpack('!II', d[4:12]); sub = parse(d, 12); out = []
    for p in sub.get(26, []):
        pr, va, l = struct.unpack('!IIB', p[:9]); out.append('%s/%d %d %d' % (socket.inet_ntop(socket.AF_INET6, p[9:25]), l, pr, va))
    for x in sub.get(13, []): out.append('status=%d' % struct.unpack('!H', x[:2]))
    return 'T1=%d T2=%d %s' % (t1, t2, ','.join(out)), (out[0].split(' ')[0] if out and '/' in out[0] else None)
name = {2: 'ADVERTISE', 7: 'REPLY'}
try:
    if mode == 'rapid':
        t, o = send(1, opt(14, b'') + ia_pd())
        print(name.get(t, t), iapd(o)[0], 'rapid' if 14 in o else '-')
    elif mode == 'solicit':
        t, o = send(1, ia_pd() + opt(3, struct.pack('!III', 9, 0, 0)))
        txt, pfx = iapd(o)
        na = '-'
        if 3 in o:
            sub = parse(o[3][0], 12)
            na = socket.inet_ntop(socket.AF_INET6, sub[5][0][:16]) if 5 in sub else 'status=%d' % struct.unpack('!H', sub[13][0][:2])
        print(name.get(t, t), txt, 'pref=%d' % o[7][0][0] if 7 in o else '-', 'na=%s' % na)
        if pfx:
            t, o = send(3, opt(2, o[2][0]) + ia_pd(pfx))
            dns = socket.inet_ntop(socket.AF_INET6, o[23][0][:16]) if 23 in o else '-'
            print(name.get(t, t), iapd(o)[0], dns)
    elif mode == 'renew':
        t, o = send(1, ia_pd(sys.argv[4]))
        print(name.get(t, t), iapd(o)[0])
    elif mode == 'release':
        t, o = send(1, ia_pd()); pfx = iapd(o)[1]
        t, o = send(8, opt(2, o[2][0]) + ia_pd(pfx))
        print(name.get(t, t), 'status=%d' % struct.unpack('!H', o[13][0][:2]) if 13 in o else '-')
except socket.timeout:
    print('TIMEOUT')
EOF
		cat > "$D/rs.py" <<'EOF'
# a router solicitation; the advertisement: "RA flags=<hex> lifetime=<s> mtu=<n> rdnss=<address> pio=<n> from=<address>"
import socket, struct, sys
ifc = sys.argv[1]; idx = socket.if_nametoindex(ifc)
s = socket.socket(socket.AF_INET6, socket.SOCK_RAW, socket.IPPROTO_ICMPV6)
s.setsockopt(socket.SOL_SOCKET, socket.SO_BINDTODEVICE, ifc.encode())
s.setsockopt(socket.IPPROTO_IPV6, socket.IPV6_MULTICAST_HOPS, 255)
s.settimeout(5)
s.sendto(bytes([133, 0, 0, 0, 0, 0, 0, 0]), ('ff02::2', 0, 0, idx))
try:
    while True:
        b, a = s.recvfrom(2000)
        if b[0] != 134: continue
        o, mtu, rd, pio = 16, '-', '-', 0
        while o + 2 <= len(b) and b[o + 1]:
            t, l = b[o], b[o + 1] * 8
            if t == 5: mtu = struct.unpack('!I', b[o + 4:o + 8])[0]
            if t == 25: rd = socket.inet_ntop(socket.AF_INET6, b[o + 8:o + 24])
            if t == 3: pio += 1
            o += l
        print('RA flags=%02x lifetime=%d mtu=%s rdnss=%s pio=%d from=%s' % (b[5], struct.unpack('!H', b[6:8])[0], mtu, rd, pio, a[0].split('%')[0]))
        break
except socket.timeout:
    print('TIMEOUT')
EOF
		# lan1: this device, rtr: the routers on LAN1 (one namespace)
		unshare -rnm sh -c "
			mount -t sysfs sysfs /sys
			ip link add lan1 type veth peer name rtr && ip link set lo up &&
			for i in lan1 rtr all default; do echo 0 > /proc/sys/net/ipv6/conf/\$i/accept_dad; done
			ip link set lan1 up && ip link set rtr up && ip addr add fe80::1/64 dev lan1 nodad && sleep 1
			cd '$D'
			'$W/nbdhcp6d' -i lan1 -s fe80::1 -p 2001:db8:100::/60 -t 300 -d 2001:db8::53 -m 1492 -l '$D/l6a' & P=\$!; sleep 0.5
			'$PY' -I rs.py rtr > r1
			'$PY' -I dhcp6c.py rtr 0003000102000000000a solicit > r2
			ip -6 route show dev lan1 | grep via > r3
			'$PY' -I dhcp6c.py rtr 0003000102000000000b solicit >> r2
			'$PY' -I dhcp6c.py rtr 0003000102000000000a release >> r2
			ip -6 route show dev lan1 | grep -c via >> r3
			'$PY' -I dhcp6c.py rtr 0003000102000000000b rapid >> r2
			kill \$P; wait \$P
			ip -6 route show dev lan1 | grep -c via >> r3
			'$W/nbdhcp6d' -i lan1 -s fe80::1 -p 2001:db8:100::/56 -L 58 -t 600 -l '$D/l6b' -k '$D/k6' -P & P=\$!; sleep 0.5
			for m in 0a 0b 0a 0c 0d 0e; do '$PY' -I dhcp6c.py rtr 0003000102000000\${m}00 rapid >> q1; done
			kill \$P; wait \$P
			'$W/nbdhcp6d' -i lan1 -s fe80::1 -p 2001:db8:100::/56 -L 58 -t 600 -l '$D/l6b' -k '$D/k6' -P & P=\$!; sleep 0.5
			ip -6 route show dev lan1 | grep -c via > q2
			'$PY' -I dhcp6c.py rtr 00030001020000000e00 rapid >> q2
			kill \$P; wait \$P
			'$W/nbdhcp6d' -i lan1 -s fe80::1 -p 2001:db8:200::/56 -L 58 -t 600 -l '$D/l6b' -k '$D/k6' -P & P=\$!; sleep 0.5
			'$PY' -I dhcp6c.py rtr 00030001020000000c00 renew 2001:db8:100:80::/58 > q3
			kill \$P; wait \$P" >/dev/null 2>&1
		check "RA: managed and other flags, router lifetime 1800, MTU, DNS, no prefix, from fe80::1" sh -c "
			[ \"\$(cat '$D/r1')\" = 'RA flags=c0 lifetime=1800 mtu=1492 rdnss=2001:db8::53 pio=0 from=fe80::1' ]"
		check "DHCPv6: the whole prefix to the router, an address of it (IA_NA), DNS; the route to its link-local address" sh -c "
			[ \"\$(sed -n 1p '$D/r2')\" = 'ADVERTISE T1=150 T2=240 2001:db8:100::/60 300 300 pref=255 na=2001:db8:100:f:ffff:ffff:ffff:fffe' ] &&
			[ \"\$(sed -n 2p '$D/r2')\" = 'REPLY T1=150 T2=240 2001:db8:100::/60 300 300 2001:db8::53' ] &&
			grep -q '^2001:db8:100::/60 via fe80::' '$D/r3'"
		check "DHCPv6: a second router waits (NoPrefixAvail, NoAddrsAvail); a release frees the prefix and its route" sh -c "
			[ \"\$(sed -n 3p '$D/r2')\" = 'ADVERTISE T1=0 T2=0 status=6 pref=255 na=status=2' ] &&
			[ \"\$(sed -n 4p '$D/r2')\" = 'REPLY status=0' ] && [ \"\$(sed -n 2p '$D/r3')\" = 0 ] &&
			[ \"\$(sed -n 5p '$D/r2')\" = 'REPLY T1=150 T2=240 2001:db8:100::/60 300 300 rapid' ] &&
			[ \"\$(sed -n 3p '$D/r3')\" = 0 ]"
		check "DHCPv6 parts: each router its own /58, the same again, none when all are taken" sh -c "
			[ \"\$(cut -d' ' -f4 '$D/q1' | tr '\n' ',')\" = '2001:db8:100::/58,2001:db8:100:40::/58,2001:db8:100::/58,2001:db8:100:80::/58,2001:db8:100:c0::/58,status=6,' ]"
		check "DHCPv6 parts: a restart keeps the static leases and the routes" sh -c "
			[ \"\$(sed -n 1p '$D/q2')\" = 4 ] && grep -q 'status=6' '$D/q2' &&
			[ \"\$(tr '\n' ',' < '$D/k6')\" = '00030001020000000a00 0,00030001020000000b00 1,00030001020000000c00 2,00030001020000000d00 3,' ]"
		check "DHCPv6 parts: a new prefix of the ISP, the same place in it; the old prefix with lifetime 0" sh -c "
			[ \"\$(cat '$D/q3')\" = 'ADVERTISE T1=300 T2=480 2001:db8:200:80::/58 600 600,2001:db8:100:80::/58 0 0' ]"
		# a renewal of the ISP lease: new ends of the lifetimes by SIGHUP, the
		# same process, its routes kept
		unshare -rnm sh -c "
			mount -t sysfs sysfs /sys
			ip link add lan1 type veth peer name rtr && ip link set lo up &&
			for i in lan1 rtr all default; do echo 0 > /proc/sys/net/ipv6/conf/\$i/accept_dad; done
			ip link set lan1 up && ip link set rtr up && ip addr add fe80::1/64 dev lan1 nodad && sleep 1
			cd '$D'
			n=\$(date +%s); echo \$((n + 100)) \$((n + 200)) > life6
			'$W/nbdhcp6d' -i lan1 -s fe80::1 -p 2001:db8:100::/60 -t 300 -u life6 -l '$D/l6c' & P=\$!; sleep 0.5
			'$PY' -I dhcp6c.py rtr 00030001020000000f00 rapid > q4
			echo \$((n + 90000)) \$((n + 180000)) > life6; kill -HUP \$P; sleep 1.5
			'$PY' -I dhcp6c.py rtr 00030001020000000f00 rapid >> q4
			kill -0 \$P && echo alive >> q4
			ip -6 route show dev lan1 | grep -c via >> q4
			kill \$P; wait \$P" >/dev/null 2>&1
		check "DHCPv6: lifetimes at most to the end of those of the ISP; new ends by SIGHUP without a restart, the route kept" sh -c "
			set -- \$(sed -n 1p '$D/q4'); [ \"\$1 \$4\" = 'REPLY 2001:db8:100::/60' ] && [ \$5 -le 100 ] && [ \$5 -ge 95 ] && [ \$6 -le 200 ] && [ \$6 -ge 195 ] &&
			[ \"\$(sed -n 2p '$D/q4')\" = 'REPLY T1=150 T2=240 2001:db8:100::/60 300 300 rapid' ] &&
			[ \"\$(sed -n 3p '$D/q4')\" = alive ] && [ \"\$(sed -n 4p '$D/q4')\" = 1 ]"
	else
		skp "DHCPv6 exchange on veth ports" "no gcc, python3, ip or user namespaces"
	fi
	# Reconfigure: MD5, HMAC-MD5 and the key file of nbreconf.c; FORCERENEW and
	# DHCPv6 Reconfigure signed with the key of the router, none without it;
	# the service: LAN1 off and on only for a router without a nonce
	if command -v gcc >/dev/null; then
		gcc -std=gnu11 -Wall -Wextra -Werror -I"$src" -o "$W/reconf_test" "$TOP/tests/reconf_test.c" "$src/nbreconf.c" 2>"$W/gcc.err" &&
			check "Reconfigure: MD5 (RFC 1321), HMAC-MD5 (RFC 2202), key file mode 600, replay counter" sh -c "
				'$W/reconf_test' '$D/keys.t' | tail -n 1 | grep -q ' 0 failed'" ||
			bad "reconf_test compiles" "$(cat "$W/gcc.err")"
	else
		skp "reconf_test" "no gcc"
	fi
	if [ -x "$W/nbdhcpd" ] && [ -n "$PY" ] && command -v ip >/dev/null && command -v nsenter >/dev/null &&
	   unshare -rnm true 2>/dev/null; then
		cat > "$D/fr4.py" <<'EOF'
# the router of DHCPv4 Reconfigure, on a UDP socket of its own namespace
#   fr4.py lease <ifname> <MAC> cap|nocap <nonce file>
#     DISCOVER, REQUEST (with or without option 145): "ACK <address> nonce|no-nonce|TIMEOUT"
#   fr4.py wait <ifname> <MAC> <nonce file>
#     waits for a FORCERENEW, checks its HMAC-MD5 with the nonce, renews (RFC 3203):
#     "FORCERENEW signed|unsigned <xid> <NAK|ACK> <new address>" or TIMEOUT
import hmac, random, socket, struct, sys
mode, ifc, mac = sys.argv[1], sys.argv[2], bytes.fromhex(sys.argv[3].replace(':', ''))
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
s.setsockopt(socket.SOL_SOCKET, socket.SO_BINDTODEVICE, ifc.encode())
s.bind(('0.0.0.0', 68)); s.settimeout(3 if mode == 'lease' else 12)
CAP = bytes([145, 1, 1])
def opts(b):
    o, r, at = 240, {}, {}
    while o < len(b) and b[o] != 255:
        if b[o] == 0: o += 1; continue
        r[b[o]] = b[o + 2:o + 2 + b[o + 1]]; at[b[o]] = o + 2; o += 2 + b[o + 1]
    return r, at
def ask(t, more=b'', ciaddr=b'\0' * 4, to='255.255.255.255'):
    xid = random.randrange(1, 1 << 30)
    d = struct.pack('!BBBBIHH', 1, 1, 6, 0, xid, 0, 0x8000) + ciaddr + b'\0' * 12 + mac + b'\0' * 202
    s.sendto(d + struct.pack('!I', 0x63825363) + bytes([53, 1, t]) + more + b'\xff', (to, 67))
    while True:
        b = s.recv(2000)
        if struct.unpack('!I', b[4:8])[0] == xid: return b[16:20], opts(b)[0]
def lease(cap):
    y, o = ask(1, cap)
    y, o = ask(3, bytes([50, 4]) + y + bytes([54, 4]) + o[54] + cap)
    a = o.get(90, b'')
    return y, o, a[12:28] if a[:3] == b'\x03\x01\x00' and a[11:12] == b'\x01' else None
try:
    if mode == 'lease':
        y, o, n = lease(CAP if sys.argv[4] == 'cap' else b'')
        if n: open(sys.argv[5], 'w').write(n.hex())
        print({5: 'ACK', 6: 'NAK'}[o[53][0]], socket.inet_ntoa(y), 'nonce' if n else 'no-nonce')
    else:
        nonce = bytes.fromhex(open(sys.argv[4]).read())
        while True:
            b, a = s.recvfrom(2000)
            o, at = opts(b)
            if o.get(53) == b'\x09': break
        h = at[90] + 12 if 90 in at else 0
        ok = h and hmac.new(nonce, b[:h] + b'\0' * 16 + b[h + 16:], 'md5').digest() == b[h:h + 16]
        old = b[12:16]
        _, n = ask(3, CAP, ciaddr=old, to=a[0])
        y, o, _ = lease(CAP)
        print('FORCERENEW', 'signed' if ok else 'unsigned', struct.unpack('!I', b[4:8])[0],
              {5: 'ACK', 6: 'NAK'}[n[53][0]], socket.inet_ntoa(y))
except socket.timeout:
    print('TIMEOUT')
EOF
		# lan1: this device; the router in a namespace of its own, so the
		# FORCERENEW to its old address goes over the link
		unshare -rnm sh -c "
			unshare -n sleep 60 & C=\$!; sleep 0.3
			c() { nsenter -t \$C -n \"\$@\"; }
			ip link add lan1 type veth peer name rtr netns \$C && ip link set lo up && ip link set lan1 up &&
			ip addr add 198.51.100.1/32 dev lan1 && c ip link set lo up && c ip link set rtr up
			for k in all lan1; do echo 0 > /proc/sys/net/ipv4/conf/\$k/rp_filter; done
			c sh -c 'for k in all rtr; do echo 0 > /proc/sys/net/ipv4/conf/\$k/rp_filter; done'
			cd '$D'; rm -f k4 f4 fl4
			'$W/nbdhcpd' -i lan1 -s 198.51.100.1 -a 60.50.1.2 -a 60.50.1.3 -t 300 -l '$D/fl4' -r '$D/k4' & P=\$!; sleep 0.3
			c '$PY' -I fr4.py lease rtr 02:00:00:00:00:0a cap n0a > f4
			c '$PY' -I fr4.py lease rtr 02:00:00:00:00:0b nocap n0b >> f4
			kill \$P; wait \$P
			stat -c %a k4 >> f4
			ip route add 60.50.1.2/32 dev lan1; ip route add 60.50.1.3/32 dev lan1
			c ip addr add 60.50.1.2/32 dev rtr; c ip route add 198.51.100.1 dev rtr
			'$W/nbdhcpd' -i lan1 -s 198.51.100.1 -a 60.50.9.9 -t 300 -l '$D/fl4' -r '$D/k4' \
				-f 02:00:00:00:00:0a=60.50.1.2 -f 02:00:00:00:00:0b=60.50.1.3 -v 2> log4 & P=\$!
			c '$PY' -I fr4.py wait rtr 02:00:00:00:00:0a n0a >> f4
			sleep 7; kill \$P; wait \$P
			'$W/nbdhcpd' -i lan1 -s 198.51.100.1 -a 60.50.9.9 -t 300 -l '$D/fl4' -r '$D/k4' -v 2>> log4 & P=\$!; sleep 0.3
			c '$PY' -I fr4.py lease rtr 02:00:00:00:00:0a nocap n0c >> f4
			kill \$P; wait \$P; kill \$C" >/dev/null 2>&1
		check "FORCERENEW: a router that asks (option 145) gets a nonce, one that does not gets none; key file mode 600" sh -c "
			[ \"\$(sed -n 1,3p '$D/f4' | tr '\n' ',')\" = 'ACK 60.50.1.2 nonce,ACK 60.50.1.3 no-nonce,600,' ]"
		check "FORCERENEW: signed with the nonce, xid 0, to the old address; its renewal a NAK, then the new address" sh -c "
			[ \"\$(sed -n 4p '$D/f4')\" = 'FORCERENEW signed 0 NAK 60.50.9.9' ] &&
			[ \"\$(grep -c 'DHCPFORCERENEW to 60.50.1.2 ' '$D/log4')\" = 1 ] && grep -q 'DHCPFORCERENEW: 02:00:00:00:00:0a renews' '$D/log4'"
		check "FORCERENEW: none without a nonce (RFC 3203 section 4)" sh -c "
			grep -q 'no DHCPFORCERENEW to 60.50.1.3 02:00:00:00:00:0b: it has no nonce' '$D/log4' &&
			! grep -q '^DHCPFORCERENEW to 60.50.1.3 ' '$D/log4'"
		check "FORCERENEW: a DISCOVER without option 145 drops the nonce" sh -c "
			[ \"\$(sed -n 5p '$D/f4')\" = 'ACK 60.50.9.9 no-nonce' ] && ! grep -q '^02:00:00:00:00:0a ' '$D/k4' &&
			grep -q '02:00:00:00:00:0a: no option 145 any more' '$D/log4'"
	else
		skp "FORCERENEW exchange" "no gcc, python3, ip, nsenter or user namespaces"
	fi
	if [ -x "$W/nbdhcp6d" ] && [ -n "$PY" ] && command -v ip >/dev/null && unshare -rnm true 2>/dev/null; then
		cat > "$D/rc6.py" <<'EOF'
# the router of DHCPv6 Reconfigure
#   rc6.py lease <ifname> <DUID hex> accept|noaccept <key file>
#     rapid commit Solicit of a prefix: "REPLY <prefix/len> key|no-key accept|-"
#   rc6.py renew <ifname> <DUID hex> <key file> <prefix/len>
#     a Renew without Reconfigure Accept (as RouterOS): "RENEW key|no-key"
#   rc6.py wait <ifname> <DUID hex> <key file> <old prefix/len>
#     waits for a Reconfigure, checks its HMAC-MD5 with the key, renews:
#     "RECONFIGURE signed|unsigned <xid> <msg-type> <prefix/len:valid>,..." or TIMEOUT
import hmac, random, socket, struct, sys
mode, ifc, duid = sys.argv[1], sys.argv[2], bytes.fromhex(sys.argv[3])
idx = socket.if_nametoindex(ifc)
s = socket.socket(socket.AF_INET6, socket.SOCK_DGRAM)
s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.setsockopt(socket.SOL_SOCKET, socket.SO_BINDTODEVICE, ifc.encode())
s.bind(('::', 546)); s.settimeout(3 if mode != 'wait' else 12)
def opt(c, d): return struct.pack('!HH', c, len(d)) + d
def parse(b, o=4):
    r = {}
    while o + 4 <= len(b):
        c, l = struct.unpack('!HH', b[o:o + 4]); r.setdefault(c, []).append((b[o + 4:o + 4 + l], o + 4)); o += 4 + l
    return r
def ia_pd(pfx=None):
    d = struct.pack('!III', 1, 0, 0)
    if pfx:
        a, l = pfx.split('/')
        d += opt(26, struct.pack('!IIB', 300, 300, int(l)) + socket.inet_pton(socket.AF_INET6, a))
    return opt(25, d)
def send(t, opts):
    xid = random.randrange(1, 1 << 24).to_bytes(3, 'big')
    s.sendto(bytes([t]) + xid + opt(1, duid) + opts, ('ff02::1:2', 547, 0, idx))
    while True:
        b, a = s.recvfrom(2000)
        if b[1:4] == xid: return b[0], parse(b)
def key_of(o):
    a = o.get(11, [(b'', 0)])[0][0]
    return a[12:28] if a[:3] == b'\x03\x01\x00' and a[11:12] == b'\x01' else None
def prefixes(o):
    out = []
    for p, _ in parse(o[25][0][0], 12).get(26, []):
        out.append('%s/%d:%d' % (socket.inet_ntop(socket.AF_INET6, p[9:25]), p[8], struct.unpack('!I', p[4:8])[0]))
    return out
try:
    if mode == 'lease':
        acc = opt(20, b'') if sys.argv[4] == 'accept' else b''
        t, o = send(1, opt(14, b'') + acc + ia_pd())
        k = key_of(o)
        if k: open(sys.argv[5], 'w').write(k.hex())
        open(sys.argv[5] + '.sid', 'w').write(o[2][0][0].hex())
        print({7: 'REPLY', 2: 'ADVERTISE'}.get(t, t), prefixes(o)[0].rsplit(':', 1)[0],
              'key' if k else 'no-key', 'accept' if 20 in o else '-')
    elif mode == 'renew':
        sid = bytes.fromhex(open(sys.argv[4] + '.sid').read())
        t, o = send(5, opt(2, sid) + ia_pd(sys.argv[5]))
        print('RENEW', 'key' if key_of(o) else 'no-key')
    else:
        key = bytes.fromhex(open(sys.argv[4]).read())
        while True:
            b, a = s.recvfrom(2000)
            if b[0] == 10: break
        q = parse(b)
        h = q[11][0][1] + 12 if 11 in q else 0
        ok = h and hmac.new(key, b[:h] + b'\0' * 16 + b[h + 16:], 'md5').digest() == b[h:h + 16] and q[1][0][0] == duid
        t, o = send(5, opt(2, q[2][0][0]) + ia_pd(sys.argv[5]))
        print('RECONFIGURE', 'signed' if ok else 'unsigned', int.from_bytes(b[1:4], 'big'), q[19][0][0][0], ','.join(prefixes(o)))
except socket.timeout:
    print('TIMEOUT')
EOF
		unshare -rnm sh -c "
			mount -t sysfs sysfs /sys
			ip link add lan1 type veth peer name rtr && ip link set lo up &&
			for i in lan1 rtr all default; do echo 0 > /proc/sys/net/ipv6/conf/\$i/accept_dad; done
			ip link set lan1 up && ip link set rtr up && ip addr add fe80::1/64 dev lan1 nodad && sleep 1
			LL=\$(ip -6 -o addr show dev rtr scope link | sed -n 's/.*inet6 \([^/]*\).*/\1/p')
			cd '$D'; rm -f k6 m6 l6r
			'$W/nbdhcp6d' -i lan1 -s fe80::1 -p 2001:db8:100::/56 -L 57 -t 300 -l '$D/l6r' -r '$D/k6' & P=\$!; sleep 0.5
			'$PY' -I rc6.py lease rtr 0003000102000000aa01 accept ka > m6
			'$PY' -I rc6.py lease rtr 0003000102000000aa02 noaccept kb >> m6
			'$PY' -I rc6.py renew rtr 0003000102000000aa01 ka 2001:db8:100::/57 >> m6
			kill \$P; wait \$P; cp k6 k6a
			'$W/nbdhcp6d' -i lan1 -s fe80::1 -p 2001:db8:200::/56 -L 57 -t 300 -l '$D/l6r' -r '$D/k6' \
				-f 0003000102000000aa01=\$LL -f 0003000102000000aa02=\$LL -v 2> log6 & P=\$!
			'$PY' -I rc6.py wait rtr 0003000102000000aa01 ka 2001:db8:100::/57 >> m6
			sleep 3; kill \$P; wait \$P
			'$W/nbdhcp6d' -i lan1 -s fe80::1 -p 2001:db8:200::/56 -L 57 -t 300 -l '$D/l6r' -r '$D/k6' -v 2>> log6 & P=\$!; sleep 0.5
			'$PY' -I rc6.py lease rtr 0003000102000000aa01 noaccept kc >> m6
			kill \$P; wait \$P" >/dev/null 2>&1
		check "DHCPv6 Reconfigure: a router with Reconfigure Accept gets the key, one without gets none" sh -c "
			[ \"\$(sed -n 1,2p '$D/m6' | tr '\n' ',')\" = 'REPLY 2001:db8:100::/57 key accept,REPLY 2001:db8:100:80::/57 no-key -,' ]"
		check "DHCPv6 Reconfigure: a Renew without Reconfigure Accept (RouterOS) keeps the key" sh -c "
			[ \"\$(sed -n 3p '$D/m6')\" = 'RENEW no-key' ] && grep -q '^0003000102000000aa01 ' '$D/k6a'"
		check "DHCPv6 Reconfigure: signed with the key, xid 0, Renew; the new prefix and the old one with lifetime 0" sh -c "
			[ \"\$(sed -n 4p '$D/m6')\" = 'RECONFIGURE signed 0 5 2001:db8:200::/57:300,2001:db8:100::/57:0' ] &&
			[ \"\$(grep -c '^Reconfigure to ' '$D/log6')\" = 1 ] && grep -q 'Reconfigure: 0003000102000000aa01 renews' '$D/log6'"
		check "DHCPv6 Reconfigure: none without a key" sh -c "
			grep -q 'no Reconfigure to .* (DUID 0003000102000000aa02): it has no key' '$D/log6'"
		check "DHCPv6 Reconfigure: a Solicit without Reconfigure Accept drops the key" sh -c "
			[ \"\$(sed -n 5p '$D/m6')\" = 'REPLY 2001:db8:200::/57 no-key -' ] && ! grep -q '^0003000102000000aa01 ' '$D/k6' &&
			grep -q '0003000102000000aa01: no Reconfigure Accept any more' '$D/log6'"
	else
		skp "DHCPv6 Reconfigure exchange" "no gcc, python3, ip or user namespaces"
	fi

	# the service: the routers of the last session with a nonce become
	# FORCERENEW targets, a router without one takes LAN1 off and on
	{
		echo "OLD4='$D/old4' KEYS4='$D/keys4' RENEW_MAX=2 RENEW_WAIT=8 PORT=lan1 RENEW_MACS='' RENEW_IPS='' POOL='60.50.9.9'"
		echo "hb_reconf_on() { :; }; log() { echo \"log \$*\"; }; rule_set() { echo \"rule \$*\"; }; ip() { echo \"ip \$*\"; }"
		sed -n '/^renew_plan() {/,/^}/p' "$HBX"
		echo 'renew_plan; echo "rc=$? extra=$DHCP_EXTRA macs=$RENEW_MACS"'
	} > "$D/plan.sh"
	printf '%s\n' "replay 1" "02:00:00:00:00:0a 00112233445566778899aabbccddeeff" > "$D/keys4"
	printf '%s\n' "02:00:00:00:00:0a 60.50.1.2" "02:00:00:00:00:0c 60.50.9.9" > "$D/old4"
	check "service: a router with a nonce becomes a FORCERENEW target, its old address routed to LAN1 while it waits" sh -c "
		out=\$('$BB' sh '$D/plan.sh') && echo \"\$out\" | grep -qx 'rc=0 extra= -f 02:00:00:00:00:0a=60.50.1.2 macs= 02:00:00:00:00:0a' &&
		echo \"\$out\" | grep -qx 'ip route replace 60.50.1.2/32 dev lan1' && echo \"\$out\" | grep -qx 'rule 60.50.1.2/32' &&
		[ ! -f '$D/old4' ]"
	printf '%s\n' "02:00:00:00:00:0a 60.50.1.2" "02:00:00:00:00:0b 60.50.1.3" > "$D/old4"
	check "service: a router without a nonce: no FORCERENEW, LAN1 off and on" sh -c "
		out=\$('$BB' sh '$D/plan.sh') && echo \"\$out\" | grep -qx 'rc=1 extra= macs=' &&
		echo \"\$out\" | grep -q 'no FORCERENEW to 02:00:00:00:00:0b: no nonce'"
	check "service: LAN1 stays on while PPPoE is down only with Reconfigure; nbdhcpd and nbdhcp6d get the key files" sh -c "
		grep -q 'hb_reconf_on && \[ \"\$ST\" = up \] && keep=1' '$HBX' && grep -q 'args=\"\$args -r \$KEYS4\"' '$HBX' &&
		grep -q 'args=\"\$args -r \$KEYS6\"' '$HBX'"
	if [ -f "$st/usr/libexec/nijika/nbdhcpd" ]; then
		check "stage: nbdhcpd static aarch64, service enabled" sh -c "
			readelf -h '$st/usr/libexec/nijika/nbdhcpd' | grep -q AArch64 &&
			! readelf -l '$st/usr/libexec/nijika/nbdhcpd' | grep -q INTERP &&
			[ -L '$st/etc/rc.d/S96nijika-halfbridge' ]"
	else
		skp "staged nbdhcpd" "not built (./build.sh)"
	fi
	if [ -f "$st/usr/libexec/nijika/nbdhcp6d" ]; then
		check "stage: nbdhcp6d static aarch64" sh -c "
			readelf -h '$st/usr/libexec/nijika/nbdhcp6d' | grep -q AArch64 &&
			! readelf -l '$st/usr/libexec/nijika/nbdhcp6d' | grep -q INTERP"
	else
		skp "staged nbdhcp6d" "not built (./build.sh)"
	fi
}

# ----------------------------------------------------------------- redial

# /usr/lib/nijika/redial.sh and the service /usr/libexec/nijika/redial with a
# clock, an ISP and a stock spppd of its own: `spppctl down` needs CLOSE_S
# seconds, an `up` before that is ignored, an address comes 4 s after `up`
t_redial() {
	echo "redial (PPPoE Re-dial: wanted prefixes, rounds, device roles)"
	local D="${W:?}/redial" st="$TOP/build/stage" r='echo "$ST $IP $MATCH $TRIES"'
	mkdir -p "$D/hb"
	{
		cat <<EOF
uci() { [ "\$2" = get ] && sed -n "s/^\$3=//p" "$D/uci" | grep .; }
logger() { shift 4; echo "\$*" >> "$D/log"; }
EOF
		sed '/^case "\$1" in$/,$d' "$TOP/package/nijika/files/usr/libexec/nijika/redial" |
			sed -e '/^\. \/usr\/lib\/nijika\/common.sh/d' -e "s#/usr/lib/nijika/#$LIB/#" \
				-e "s#/usr/share/libubox/#$st&#" -e "s#^STATE=#RD_DIR='$D/run'; STATE=#"
		cat <<EOF
mib_get() { sed -n "s/^\$1=//p" "$D/mib"; }
vendor_up() { :; }
HB_DIR='$D/hb' CLOCK=0 FROM=0 TO=999999 READY=0 CLOSE_S=2 NEXT=1 DOWN="" STUCK=""
now() { echo \$CLOCK; }
pause() { CLOCK=\$((CLOCK + \$1)); }
sleep() { CLOCK=\$((CLOCK + \$1)); }
# the address number NEXT of $D/isp (- : none) from FROM to TO
ip() {
	local a
	a=\$(sed -n "\${NEXT}p" "$D/isp")
	[ -n "\$a" ] || a=\$(tail -n 1 "$D/isp")
	[ \$CLOCK -ge \$FROM ] && [ \$CLOCK -lt \$TO ] && [ "\$a" != - ] &&
		echo "9: ppp0    inet \$a peer 10.0.0.1/32 scope global ppp0"
}
rtk() {
	echo "\$CLOCK \$2 \$3" >> "$D/calls"
	case "\$2" in
		down)
			[ -n "\$STUCK" ] || TO=\$CLOCK
			READY=\$((CLOCK + CLOSE_S)) DOWN=1 ;;
		up)
			[ -n "\$DOWN" ] && [ \$CLOCK -ge \$READY ] || return 0
			DOWN="" FROM=\$((CLOCK + 4)) TO=999999 NEXT=\$((NEXT + 1)) ;;
	esac
}
go() { # <looks>: the loop of run()
	local i=0
	while [ \$i -lt "\$1" ]; do
		step
		case "\$ST" in closing|dialing) pause 3 ;; *) pause 5 ;; esac
		i=\$((i + 1))
	done
}
rd_load
PPP=ppp0
EOF
	} > "$D/svc.sh"
	cat > "$D/svc" <<EOF
#!/bin/sh
exec '$BB' sh -c ". '$D/svc.sh'; \$1"
EOF
	chmod +x "$D/svc"
	fresh() { rm -rf "${D:?}/run"; rm -f "${D:?}/hb/state"; : > "$D/calls"; : > "$D/log"; }
	setup() { printf '%s\n' "nijika.redial.prefix=$1" "nijika.redial.max_tries=$2" "nijika.redial.delay=$3" > "$D/uci"; }
	is() { [ "$("$D/svc" "$2")" = "$1" ]; }				# output, commands
	downs() { [ "$(grep -c down "$D/calls")" = "$1" ] && [ "$(grep -c up "$D/calls")" = "$2" ]; }
	both() { "$1" "$2" "$3" && shift 3 && "$@"; }
	setup 175.136.0.0/13 15 5
	fresh

	check "prefix: network address, host bits dropped, /8 and /32" \
		is '175.136.0.0/13 175.136.0.0/13 60.53.1.2/32 60.0.0.0/8' \
		'echo $(rd_prefix 175.136.0.0/13; rd_prefix 175.140.12.14/13; rd_prefix 60.53.1.2/32; rd_prefix 60.1.2.3/8)'
	check "prefix: no length, /0, /7, /33, 60.53, 300.1.1.1, IPv6 and other text refused" \
		is '' 'for p in 1.2.3.4 1.2.3.4/0 1.2.3.4/7 1.2.3.4/33 60.53 60.53/16 300.1.1.1/16 1.2.3.4/16/8 1.2.3.4/ /16 a.b.c.d/8 2001:db8::/32; do rd_prefix $p && echo $p; done'
	check "match: first and last address of 175.136.0.0/13, not the ones next to it" \
		is '175.136.0.0/13 175.136.0.0/13 none none none 200.0.0.0/8 1.2.3.4/32' \
		'echo $(for a in 175.136.0.0 175.143.255.255 175.135.255.255 175.144.0.0 60.53.9.9; do rd_match $a 60.48.0.0/14 175.136.0.0/13 || echo none; done; rd_match 200.1.2.3 200.0.0.0/8; rd_match 1.2.3.4 1.2.3.4/32)'
	setup '175.136.0.0/13 60.53 60.48.0.0/14' 0 1000
	check "settings: an invalid prefix left out, numbers out of range give the defaults" \
		is '175.136.0.0/13 60.48.0.0/14|60.53|15|5' 'echo "$RD_PREFIXES|$RD_INVALID|$RD_MAX|$RD_DELAY"'

	echo 175.140.12.14 > "$D/isp"; setup 175.136.0.0/13 15 5; fresh
	check "wanted address: nothing dialed" both is 'matched 175.140.12.14 175.136.0.0/13 0' "go 20; $r" downs 0 0
	printf '%s\n' 118.100.1.1 60.50.2.2 175.140.12.14 118.100.3.3 > "$D/isp"; fresh
	check "re-dial: ends at the first wanted address" both is 'matched 175.140.12.14 175.136.0.0/13 2' "go 60; $r" downs 2 2
	check "re-dial: at least the delay between down and up, unit of PON_0" \
		awk '$3 != 0 { exit 1 } $2 == "down" { t = $1 } $2 == "up" && $1 - t < 5 { exit 1 }' "$D/calls"
	check "log: the address, the prefix and the number of re-dials" grep -q '175.140.12.14, in 175.136.0.0/13 after 2 re-dials' "$D/log"

	echo 118.100.1.1 > "$D/isp"; setup 175.136.0.0/13 3 5; fresh
	check "limit: 3 re-dials, then the address stays" both is 'kept 118.100.1.1  3' "go 200; $r" downs 3 3
	fresh
	check "limit: a session the ISP ends begins a new round" \
		both is 'kept 118.100.1.1  3' "go 60; FROM=\$((CLOCK + 30)); go 80; $r" downs 6 6
	fresh
	check "limit: a new round with again" both is 'kept 118.100.1.1  3' "go 60; again; go 60; $r" downs 6 6
	fresh
	check "slow close: an ignored spppctl up is sent again" both is dialing 'CLOSE_S=12; go 8; echo $ST' downs 1 2
	fresh
	check "ISP down: 3 times spppctl up at most, no other re-dial" \
		both is 'dialing 118.100.1.1  1' "CLOSE_S=99999; go 300; $r" downs 1 3
	fresh
	check "a session that does not end: each pass counts, the limit holds" \
		both is 'kept 118.100.1.1  3' "STUCK=1; go 300; $r" downs 3 3
	echo - > "$D/isp"; fresh
	check "no address: nothing dialed" both is 'wait   0' "go 30; $r" downs 0 0
	echo 118.100.1.1 > "$D/isp"; setup '60.53 x' 3 5; fresh
	check "no valid prefix: nothing dialed" both is noprefix 'go 30; echo $ST' downs 0 0

	setup 175.136.0.0/13 3 5; fresh
	check "stop during a re-dial: dials, the connection does not stay down" \
		both is closing 'go 2; echo $ST; finish' downs 1 1
	fresh
	check "killed during a re-dial: the next start dials" \
		both is closing 'go 2; echo $ST' is dialing 'state_load; T=0 TO=0 CLOCK=6; step; echo $ST'
	check "killed during a re-dial: one down, one up" downs 1 1

	# PPPoE Half-Bridge: 198.51.100.1 on ppp0, the PPPoE address in its state
	echo 198.51.100.1 > "$D/isp"; fresh; printf 'ST=up\nWANIP=175.140.1.1\n' > "$D/hb/state"
	check "PPPoE Half-Bridge: the address comes from its state" \
		both is 'matched 175.140.1.1 175.136.0.0/13 0' "go 3; $r" downs 0 0
	printf 'ST=down\nWANIP=175.140.1.1\n' > "$D/hb/state"
	check "PPPoE Half-Bridge down: no address, 198.51.100.1 never" is '' wan_addr
	echo 175.140.2.2 > "$D/hb/swap"
	check "PPPoE Half-Bridge: the address while the service moves it to LAN1" is 175.140.2.2 wan_addr
	rm -f "$D/hb/swap"; fresh
	check "PPPoE Half-Bridge: an address missing for a moment is not a new session" both is 'kept 118.100.1.1 3' \
		"ST=kept IP=118.100.1.1 SEEN=118.100.1.1 TRIES=3
		sleep() { printf 'ST=up\nWANIP=118.100.1.1\n' > '$D/hb/state'; }
		go 5; echo \$ST \$IP \$TRIES" downs 0 0

	# rd_hold: which address PPPoE Half-Bridge gives to LAN1
	hold() { # ST IP [settings]
		mkdir -p "$D/run"; printf 'ST=%s\nIP=%s\n' "$1" "$2" > "$D/run/state"
		setup 175.136.0.0/13 3 5; printf '%s\n' nijika.redial.enabled=1 $3 >> "$D/uci"
		"$D/svc" 'rd_hold 1.2.3.4 && echo wait || echo go'
	}
	check "PPPoE Half-Bridge waits: re-dial not finished, or finished with another address" \
		[ "$(for s in 'wait ' 'closing 1.2.3.4' 'dialing 1.2.3.4' 'matched 1.2.3.5' 'kept 1.2.3.5'; do hold "${s% *}" "${s#* }"; done | sort | uniq -c | tr -d ' ')" = 5wait ]
	check "PPPoE Half-Bridge goes on: matched, used up, no prefix, not PPPoE, Mesh Node, off" \
		[ "$( { for s in 'matched 1.2.3.4' 'kept 1.2.3.4' 'noprefix ' 'nopppoe '; do hold "${s% *}" "${s#* }"; done
			hold wait '' nijika.vendor.easymesh=agent; sed -i /enabled/d "$D/uci"; "$D/svc" 'rd_hold 1.2.3.4 && echo wait || echo go'; } | sort | uniq -c | tr -d ' ')" = 6go ]

	# both services: session() of PPPoE Half-Bridge with an up() and down()
	# that move the address between ppp0 and LAN1
	{
		cat "$D/svc.sh"
		sed -n '/^session() {/,/^}/p;/^HOLD_MAX=/p' "$TOP/package/nijika/files/usr/libexec/nijika/halfbridge"
		cat <<EOF
rd_pid() { [ -z "\$DEAD" ] && echo 1; }
log() { :; }
state_hb() { printf 'ST=%s\nWANIP=%s\n' "\$1" "\$2" > '$D/hb/state'; }
up() { echo "\$1" >> '$D/hb/calls'; : > '$D/hb/dummy'; state_hb up "\$1"; }
down() { rm -f '$D/hb/dummy'; state_hb down; }
raw() { sed -n "\${NEXT}p" '$D/isp' | grep . || tail -n 1 '$D/isp'; }
alive() { [ \$CLOCK -ge \$FROM ] && [ \$CLOCK -lt \$TO ]; }
# 198.51.100.1 stays on ppp0 after the session until the service sees it
ip() {
	if [ -f '$D/hb/dummy' ]; then echo "9: ppp0    inet 198.51.100.1 peer 10.0.0.1/32 scope global ppp0"
	elif alive; then echo "9: ppp0    inet \$(raw) peer 10.0.0.1/32 scope global ppp0"; fi
}
hb() { # one pass of the loop of run() in PPPoE Half-Bridge
	local me=\$ST
	ST=\$(sed -n 's/^ST=//p' '$D/hb/state' 2>/dev/null); ST=\${ST:-down}
	if ! alive || [ "\$SESSION" != "\$FROM" ]; then
		[ "\$ST" = down ] || { ( down ); ST=down; }
		SESSION=\$FROM
	fi
	if alive && [ ! -f '$D/hb/dummy' ]; then state_save() { :; }; session "\$(raw)" 10.0.0.1; fi
	ST=\$me
	state_save() { printf '%s\n' "ST=\$ST" "IP=\$IP" > "\$STATE"; }
}
both() { local n=0; mkdir -p '$D/run'; while [ \$n -lt "\$1" ]; do step; hb; pause 2; n=\$((n + 1)); done; }
HOLD="" HOLD_N=0 DEAD="" SESSION=0
state_save() { printf '%s\n' "ST=\$ST" "IP=\$IP" > "\$STATE"; }
EOF
	} > "$D/hb.sh"
	hbrun() { # output, commands, addresses on LAN1, down, up
		fresh; rm -f "${D:?}/hb/calls" "${D:?}/hb/dummy"; : > "$D/hb/calls"
		[ "$("$BB" sh -c ". '$D/hb.sh'; $2")" = "$1" ] && [ "$(echo $(cat "$D/hb/calls"))" = "$3" ] && downs "$4" "$5"
	}
	setup 175.136.0.0/13 3 5; echo nijika.redial.enabled=1 >> "$D/uci"
	printf '%s\n' 118.100.1.1 60.50.2.2 175.140.12.14 118.100.3.3 > "$D/isp"
	check "with PPPoE Half-Bridge: LAN1 gets the wanted address only, once" \
		hbrun 'matched 175.140.12.14 2' 'both 200; echo $ST $IP $TRIES' 175.140.12.14 2 2
	printf '%s\n' 118.100.1.1 118.100.1.2 118.100.1.3 118.100.1.4 > "$D/isp"
	check "with PPPoE Half-Bridge: re-dials used up, LAN1 gets the last address, no other round" \
		hbrun 'kept 118.100.1.4 3' 'both 600; echo $ST $IP $TRIES' 118.100.1.4 3 3
	printf '%s\n' 175.140.1.1 118.100.1.1 175.140.1.3 > "$D/isp"
	check "with PPPoE Half-Bridge: the ISP ends the session, LAN1 waits for the wanted address again" \
		hbrun 'matched 175.140.1.3 1' 'both 30; NEXT=2 FROM=$((CLOCK + 9)); both 60; echo $ST $IP $TRIES' '175.140.1.1 175.140.1.3' 1 1
	echo 118.100.1.1 > "$D/isp"
	check "with PPPoE Half-Bridge: no PPPoE Re-dial service for 60 s, LAN1 gets the address" \
		hbrun '' 'DEAD=1; n=0; while [ $n -lt 29 ]; do hb; n=$((n + 1)); done; [ -s "'"$D/hb/calls"'" ] && echo early; hb; hb' 118.100.1.1 0 0
	setup 175.136.0.0/13 3 5; fresh
	check "PPPoE Half-Bridge: every new address goes through session()" sh -c "
		! grep -q '^[[:space:]]*up \"\$PUB\"' '$TOP/package/nijika/files/usr/libexec/nijika/halfbridge' &&
		grep -q '^[[:space:]]*session \"\$PUB\" \"\$PGW\"' '$TOP/package/nijika/files/usr/libexec/nijika/halfbridge'"

	printf '%s\n' ATM_VC_TBL.0.ChannelMode=2 ATM_VC_TBL.0.ifIndex=65792 > "$D/mib"
	check "PON_0: PPP unit from the ifIndex" is ppp1 'ppp_find; echo $PPP'
	printf '%s\n' ATM_VC_TBL.0.ChannelMode=1 ATM_VC_TBL.0.ifIndex=65792 > "$D/mib"
	check "PON_0: not PPPoE" is no 'ppp_find || echo no$PPP'
	: > "$D/mib"
	check "PON_0: no answer of the stock configuration, as before" is ppp0 'ppp_find && echo $PPP'

	# the init script: which settings start the service
	cat > "$D/init.sh" <<EOF
uci() { [ "\$2" = get ] && [ -z "\$NOSECTION" ] && { echo redial; return; }; [ "\$2" != batch ] || cat; }
config_load() { :; }
config_get() { eval "\$1=\\\${CFG_\$2_\$3:-\$4}"; }
config_get_bool() { config_get "\$@"; }
procd_open_instance() { echo start; }
procd_set_param() { [ "\$1" != env ] || echo "\$2"; }
procd_close_instance() { :; }
. '$TOP/package/rtk-vendor/files/etc/init.d/nijika-redial'
CFG_redial_prefix='175.136.0.0/13 60.48.0.0/14' CFG_redial_max_tries=15 CFG_redial_delay=5
EOF
	svc() { "$BB" sh -c ". '$D/init.sh'; $1 start_service" | tr '\n' ' '; }
	check "service: off by default, on with the settings in the instance, not in Bridge Mode or as a Mesh Node" \
		[ "$(svc '')|$(svc 'CFG_redial_enabled=1;')|$(svc 'CFG_redial_enabled=1; CFG_bridge_enabled=1;')|$(svc 'CFG_redial_enabled=1; CFG_vendor_easymesh=agent;')" = \
			'|start REDIAL_SETTINGS=175.136.0.0/13 60.48.0.0/14|15|5 ||' ]
	check "service: a missing nijika.redial (restored older backup) is added, off" \
		[ "$(svc 'NOSECTION=1;')" = "set nijika.redial=redial set nijika.redial.enabled='0' set nijika.redial.max_tries='15' set nijika.redial.delay='5' commit nijika " ]
	check "shipped off without a prefix, added on upgrade, service enabled at build" sh -c "
		sed -n \"/^config redial 'redial'/,/^config ui/p\" '$TOP/package/nijika-base/files/etc/config/nijika' > '$D/cfg' &&
		grep -q \"option enabled '0'\" '$D/cfg' && ! grep -q '^	list prefix' '$D/cfg' &&
		grep -q \"set nijika.redial.enabled='0'\" '$TOP/package/nijika-base/files/etc/uci-defaults/90-nijika-defaults' &&
		grep -q '^for svc in .* nijika-redial[ ;]' '$TOP/scripts/assemble.sh'"

	# redial status --json through the router's jshn (busybox, jshn under qemu)
	if command -v qemu-aarch64-static >/dev/null && [ -f "$st/usr/share/libubox/jshn.sh" ] && [ -x "$st/usr/bin/jshn" ]; then
		echo 118.100.1.1 > "$D/isp"; setup '175.140.12.14/13 60.53' 3 5; fresh
		cp "$D/svc.sh" "$D/status.sh"; echo 'status --json' >> "$D/status.sh"
		QEMU_LD_PREFIX="$st" PATH="$PATH:$st/usr/bin" qemu-aarch64-static -L "$st" "$st/bin/busybox" sh \
			"$D/status.sh" > "$D/status.json" 2>/dev/null
		pyjson "redial status: JSON (router busybox + jshn)" "$D/status.json" \
			"d['enabled'] is False and d['running'] is False and d['state'] == 'stopped' and d['ip'] == '118.100.1.1' and d['prefixes'] == ['175.136.0.0/13'] and d['invalid'] == ['60.53'] and d['max_tries'] == 3"
	else
		skp "redial status JSON" "no qemu-aarch64-static or build/stage"
	fi

	pyjson "menu: Network > PPPoE Re-dial" "$TOP/package/luci-app-nijika/root/usr/share/luci/menu.d/luci-app-nijika.json" \
		"d['admin/network/redial']['action']['path'] == 'nijika/redial'"
	pyjson "ACL: redial_status to read, redial_again to write" "$TOP/package/luci-app-nijika/root/usr/share/rpcd/acl.d/luci-app-nijika.json" \
		"'redial_status' in d['luci-app-nijika']['read']['ubus']['nijika'] and 'redial_again' in d['luci-app-nijika']['write']['ubus']['nijika']"
}

# ------------------------------------------------- WiFi defaults (first boot)

t_wifi() {
	echo "wifi (defaults written once to the stock configuration)"
	local D="$W/wifi"
	mkdir -p "$D"
	{
		echo "vendor_up() { :; }"
		echo "mib_get() { sed -n \"s/^\$1=//p\" '$D/mib'; }"
		echo "mib_set() { echo \"set \$1 \$2\" >> '$D/calls'; sed -i \"s/^\$1=.*/\$1=\$2/\" '$D/mib'; }"
		echo "apply_after() { echo \"apply \$*\" >> '$D/calls'; }"
		echo "logger() { :; }"
		echo "uci() { case \"\$2\" in get) cat '$D/step' 2>/dev/null ;; set) echo \"\${3#*=}\" > '$D/step' ;; esac; }"
	} > "$D/env.sh"
	sed '/^\. /d' "$TOP/package/rtk-vendor/files/usr/libexec/rtk/post-boot.d/35-wifi-defaults" > "$D/wd"
	wd() { # step mode width [mib entry ...] -> set calls, one line
		local step="$1" mode="$2" width="$3"
		shift 3
		printf '%s\n' "$@" WLAN_PHY_BAND_SELECT=2 WLAN1_PHY_BAND_SELECT=1 WLAN_BAND=204 WLAN1_BAND=138 \
			WLAN_CHANNELWIDTH=2 WLAN1_CHANNELWIDTH=0 WLAN_OFDMA_ENABLED=0 WLAN1_OFDMA_ENABLED=1 \
			WLAN_11NCOEXIST=1 WLAN1_11NCOEXIST=1 WLAN_MBSSIB_TBL.0.wlanBand=204 WLAN_MBSSIB_TBL.1.wlanBand=204 \
			WLAN1_MBSSIB_TBL.0.wlanBand=138 WLAN_MBSSIB_TBL.0.ssid=a WLAN1_MBSSIB_TBL.0.ssid=b > "$D/mib"
		echo "$step" > "$D/step"; : > "$D/calls"
		NIJIKA_WIFI_MODE="$mode" NIJIKA_WIFI_WIDTH="$width" "$BB" sh -c ". '$D/env.sh'; . '$D/wd'"
		grep -v FT_ENABLE "$D/calls" | tr '\n' ';'
	}
	check "B1 profile: 802.11ax only on every SSID, OFDMA, 160 MHz / 40 MHz without 20/40 coexistence" sh -c "
		[ \"$(wd 2 '5g=128 2g=128' '5g=3 2g=1')\" = 'set WLAN_BAND 128;set WLAN_MBSSIB_TBL.0.wlanBand 128;set WLAN_MBSSIB_TBL.1.wlanBand 128;set WLAN_OFDMA_ENABLED 1;set WLAN_CHANNELWIDTH 3;set WLAN1_BAND 128;set WLAN1_MBSSIB_TBL.0.wlanBand 128;set WLAN1_CHANNELWIDTH 1;set WLAN1_11NCOEXIST 0;apply wlan;' ] &&
		[ \"\$(cat '$D/step')\" = 4 ]"
	check "empty profile (A1): step 3 changes nothing, done once" sh -c "
		[ -z \"$(wd 2 '' '')\" ] && [ \"\$(cat '$D/step')\" = 4 ] && [ -z \"$(wd 3 '5g=128' '5g=3')\" ]"
	check "beacon interval: factory 300 ms -> 100 ms on 2.4 GHz (step 4), once" sh -c "
		[ \"$(wd 3 '' '' BEACON_INTERVAL=100 WLAN1_BEACON_INTERVAL=300)\" = 'set WLAN1_BEACON_INTERVAL 100;apply wlan;' ] &&
		[ \"\$(cat '$D/step')\" = 4 ] && [ -z \"$(wd 4 '' '' WLAN1_BEACON_INTERVAL=300)\" ]"
	check "beacon interval: a value set by the user stays" sh -c "
		[ -z \"$(wd 3 '' '' BEACON_INTERVAL=200 WLAN1_BEACON_INTERVAL=150)\" ]"
	check "device profiles: B1 WiFi defaults, A1 stock, recorded in /etc/nijika_release" sh -c "
		grep -qx \"DEVICE_WIFI_MODE='5g=128 2g=128'\" '$TOP/devices/dpn-fx3060v-b1/device.conf' &&
		grep -qx \"DEVICE_WIFI_WIDTH='5g=3 2g=1'\" '$TOP/devices/dpn-fx3060v-b1/device.conf' &&
		grep -qx \"DEVICE_WIFI_MODE=''\" '$TOP/devices/dpn-fx3060v-a1/device.conf' &&
		grep -q 'NIJIKA_WIFI_MODE=.\${DEVICE_WIFI_MODE' '$TOP/scripts/build-rootfs.sh' &&
		grep -q 'NIJIKA_WIFI_WIDTH=.\${DEVICE_WIFI_WIDTH' '$TOP/scripts/build-rootfs.sh'"

	# Wireless Experimental: nijika.wifi.country in flash (HW_WLAN0/1_COUNTRYSTR,
	# HW_WLAN0/1_REG_DOMAIN from wifi-countries.tsv); WiFi restart at runtime
	local C="$W/country" TSV="$TOP/package/rtk-vendor/files/usr/share/nijika/wifi-countries.tsv"
	mkdir -p "$C"
	{
		echo "config_load() { :; }"
		echo "config_get() { local v; v=\$(cat '$C/want'); [ -n \"\$v\" ] || v=\$4; eval \"\$1=\\\$v\"; }"
		echo "vendor_up() { :; }"
		echo "mib_get() { sed -n \"s/^\$1=//p\" '$C/mib'; }"
		echo "mib_set() { echo \"set \$1 \$2\" >> '$C/calls'; }"
		echo "apply_after() { echo \"apply \$*\" >> '$C/calls'; }"
		echo "logger() { :; }"
	} > "$C/env.sh"
	sed '/^\. /d' "$TOP/package/rtk-vendor/files/usr/libexec/rtk/wifi-country" > "$C/wc"
	wc_run() { # setting flash-country flash-domain [boot] -> calls, one line
		printf '%s' "$1" > "$C/want"
		printf 'HW_WLAN0_COUNTRYSTR=%s\nHW_WLAN1_COUNTRYSTR=%s\nHW_WLAN0_REG_DOMAIN=%s\nHW_WLAN1_REG_DOMAIN=%s\n' "$2" "$2" "$3" "$3" > "$C/mib"
		: > "$C/calls"
		TABLE="$TSV" "$BB" sh -c ". '$C/env.sh'; set -- $4; . '$C/wc'"
		tr '\n' ';' < "$C/calls"
	}
	check "country: stock flash MY/3 -> US/1 (FCC) at boot, no WiFi restart" \
		sh -c "[ \"$(wc_run '' MY 3 boot)\" = 'set HW_WLAN0_COUNTRYSTR US;set HW_WLAN0_REG_DOMAIN 1;set HW_WLAN1_COUNTRYSTR US;set HW_WLAN1_REG_DOMAIN 1;' ]"
	check "country: change at runtime restarts WiFi; lower case accepted" \
		sh -c "[ \"$(wc_run jp US 1)\" = 'set HW_WLAN0_COUNTRYSTR JP;set HW_WLAN0_REG_DOMAIN 6;set HW_WLAN1_COUNTRYSTR JP;set HW_WLAN1_REG_DOMAIN 6;apply wlan;' ]"
	check "country: flash already right, nothing written; unknown code keeps the flash" \
		sh -c "[ -z \"$(wc_run US US 1)$(wc_run MY MY 3)$(wc_run XX MY 3)$(wc_run default MY 3)\" ]"
	check "country: wrong REG_DOMAIN alone is corrected (AU, ACMA -> ETSI 3)" \
		sh -c "[ \"$(wc_run AU AU 1)\" = 'set HW_WLAN0_REG_DOMAIN 3;set HW_WLAN1_REG_DOMAIN 3;apply wlan;' ]"
	check "country table: 238 countries, domains of the stock list, the countries of the LuCI list" "$PY" -I -c "
import re, sys
rows = [l.rstrip('\n').split('\t') for l in open(sys.argv[1])]
assert len(rows) == 238 and all(len(r) == 3 for r in rows), len(rows)
assert {r[2] for r in rows} <= {'1', '2', '3', '6', '11', '13', '15'}
d = {r[0]: r[2] for r in rows}
assert (d['US'], d['MY'], d['AU'], d['JP'], d['CA'], d['CN']) == ('1', '3', '3', '6', '2', '13'), d
js = open(sys.argv[2]).read()
assert set(re.findall(r\"([A-Z]{2}):\", js[js.index('var COUNTRIES'):js.index('.split(')])) == set(d)
" "$TSV" "$TOP/package/luci-app-nijika/htdocs/luci-static/resources/view/nijika/settings.js"
	check "country: one option, US, old per-radio options dropped on upgrade" sh -c "
		grep -q \"option country 'US'\" '$TOP/package/nijika-base/files/etc/config/nijika' &&
		! grep -q 'country_wlan' '$TOP/package/nijika-base/files/etc/config/nijika' &&
		grep -q \"set nijika.wifi.country='US'\" '$TOP/package/nijika-base/files/etc/uci-defaults/90-nijika-defaults' &&
		grep -q 'delete nijika.wifi.country_wlan1' '$TOP/package/nijika-base/files/etc/uci-defaults/90-nijika-defaults'"
}

# ------------------------------------------- native helpers (rtk-apply)

t_helpers() {
	echo "helpers (rtk-apply against the stock libraries)"
	local bin="$TOP/build/helpers/rtk-apply" rtk="$TOP/build/stage/rtk"
	[ -x "$bin" ] || { skp "rtk-apply" "not built (./build.sh assemble)"; return; }
	readelf -d "$bin" | grep NEEDED > "$W/needed"
	check "DT_NEEDED: librtk.so and libmib.so.0 by name, no build-host paths" sh -c "
		grep -qF '[librtk.so]' '$W/needed' && grep -qF '[libmib.so.0]' '$W/needed' && ! grep -q / '$W/needed'"
	check "symbol versions within the stock glibc 2.30" sh -c "
		[ -z \"\$(readelf -V '$bin' | grep -oE 'GLIBC_2\.[0-9]+' | awk -F. '\$2 > 30')\" ]"
	if command -v qemu-aarch64-static >/dev/null && [ -f "$rtk/lib/libmib.so" ]; then
		check "loads with every symbol bound (qemu, stock /lib)" sh -c "
			cp '$bin' '$rtk/bin/rtk-apply' &&
			LD_BIND_NOW=1 qemu-aarch64-static -L '$rtk' '$rtk/bin/rtk-apply' 2>&1 | grep -q '^usage: rtk-apply'"
	else
		skp "qemu load test" "no qemu-aarch64-static or stock tree"
	fi
	logrelay_tests
	local st="$TOP/build/stage"
	if [ -d "$st/etc/rc.d" ]; then
		check "reboot releases the WAN: K10rtk-vendor -> shutdown()" sh -c "
			[ -L '$st/etc/rc.d/K10rtk-vendor' ] && grep -q '^shutdown()' '$st/etc/init.d/rtk-vendor' &&
			[ -x '$st/usr/libexec/rtk/vendor-shutdown' ]"
		check "uci mirror commits configd's delayed writes before it reads flash back" sh -c "
			awk '/push < /{p=NR} /if apply_after /{c=NR} /^\tdump > /{d=NR} END{exit !(p && c > p && d > c)}' '$st/usr/libexec/rtk/uci-mirror' &&
			awk '/^apply_after\(\)/{f=1} f && /mib_commit/{m=1} f && /apply_run/{exit !m} END{exit !m}' '$st/usr/lib/nijika/apply.sh' &&
			grep -q 'mib commit cs now' '$st/usr/lib/nijika/common.sh'"
		check "LuCI: stock pages and the PON / Nijika menus" "$PY" -I -c "
import json, sys
d = json.load(open(sys.argv[1]))
views = {v.get('action', {}).get('path') for v in d.values()}
assert {'nijika/wan', 'nijika/lan', 'nijika/wlan', 'nijika/portfw', 'nijika/dmz', 'nijika/qos', 'nijika/voip', 'nijika/upnp', 'nijika/gpon'} <= views, views
assert d['admin/services/voip']['order'] < d['admin/services/upnp']['order'] < d['admin/services/ddns']['order']
assert 'nijika/omci' not in views
assert d['admin/nijika/identity']['depends']['uci'] == {'nijika': {'ui': {'developer': '1'}}}
order = sorted((v['order'], k) for k, v in d.items() if k.startswith('admin/nijika/'))
assert [k for _, k in order] == ['admin/nijika/auth', 'admin/nijika/identity', 'admin/nijika/status', 'admin/nijika/provision'], order
assert {'admin/nijikawrt/settings', 'admin/nijikawrt/firmware', 'admin/nijikawrt/mib'} <= set(d)
" "$st/usr/share/luci/menu.d/luci-app-nijika.json"
		check "stock TR-069 client / SNMP agent behind their wrappers, real ones kept" sh -c "
			grep -q 'NijikaWrt wrapper' '$st/rtk/bin/cwmpClient' && grep -q 'NijikaWrt wrapper' '$st/rtk/bin/snmpd' &&
			[ -x '$st/rtk/lib/nijika/cwmpClient' ] && [ -x '$st/rtk/lib/nijika/snmpd' ] &&
			grep -q 'stock-services boot' '$st/usr/libexec/rtk/vendor-boot' &&
			grep -q \"option tr069 '0'\" '$st/etc/config/nijika'"
		check "Overview: System, notice (forks), OLT rows, Fibre (GPON) or Mesh, WAN, memory, storage (no empty OpenWrt cards)" sh -c "
			[ \"\$(ls '$st/www/luci-static/resources/view/status/include' | tr '\n' ' ')\" = '10_system.js 11_nijika_notice.js 12_nijika_system.js 15_nijika.js 17_nijika_wan.js 20_memory.js 25_storage.js ' ]"
		check "EasyMesh role pinned before the stock WiFi starts" sh -c "
			grep -q 'easymesh-pin boot' '$st/usr/libexec/rtk/vendor-boot' && [ -x '$st/usr/libexec/rtk/easymesh-pin' ] &&
			grep -q \"option easymesh 'controller'\" '$st/etc/config/nijika'"
		check "WiFi country in flash before the stock WiFi starts, US by default" sh -c "
			grep -q 'wifi-country boot' '$st/usr/libexec/rtk/vendor-boot' && [ -x '$st/usr/libexec/rtk/wifi-country' ] &&
			grep -q '^/usr/libexec/rtk/wifi-country' '$st/usr/libexec/rtk/apply-settings' &&
			[ -s '$st/usr/share/nijika/wifi-countries.tsv' ] && [ ! -e '$st/rtk/lib/nijika/wifi-country' ] &&
			grep -q \"option country 'US'\" '$st/etc/config/nijika'"
		check "factory reset: /sbin/firstboot resets the stock configuration, then factoryreset" sh -c "
			grep -q '/usr/libexec/rtk/stock-reset' '$st/sbin/firstboot' && grep -q 'exec /sbin/factoryreset' '$st/sbin/firstboot' &&
			[ -x '$st/sbin/firstboot' ] && [ -x '$st/usr/libexec/rtk/stock-reset' ] && [ ! -e '$st/usr/libexec/rtk/firstboot' ]"
		check "stock hostapd behind its wrapper (BSS colouring), real one kept" sh -c "
			grep -q 'NijikaWrt wrapper' '$st/rtk/bin/hostapd' && [ -x '$st/rtk/lib/nijika/hostapd' ] &&
			grep -q \"option bss_color_wlan0 '1'\" '$st/etc/config/nijika' &&
			grep -q \"option twt_wlan0 '1'\" '$st/etc/config/nijika' &&
			grep -q \"option superchannel_wlan0 '0'\" '$st/etc/config/nijika'"
		check "WiFi defaults hook runs before the uci mirror, once" sh -c "
			[ -x '$st/usr/libexec/rtk/post-boot.d/35-wifi-defaults' ] &&
			grep -q 'nijika.vendor.wifi_defaults' '$st/usr/libexec/rtk/post-boot.d/35-wifi-defaults'"
		check "rpcd: WPS and EasyMesh methods are granted" sh -c "
			grep -q '\"easymesh_set\"' '$st/usr/share/rpcd/acl.d/luci-app-nijika.json' &&
			grep -q '\"wps\"' '$st/usr/share/rpcd/acl.d/luci-app-nijika.json' &&
			grep -q 'easymesh_pair) m_easymesh_pair' '$st/usr/libexec/rpcd/nijika'"
		if [ -d "$st/usr/lib/nijika/kmod/5.10.70" ]; then
			check "stage: the WireGuard modules in /lib/modules/5.10.70 (ubox insmod needs the folder), no /etc/modules.d" sh -c "
				[ -L '$st/lib/modules/5.10.70' ] && [ -f '$st/lib/modules/5.10.70/wireguard.ko' ] &&
				[ \"\$(readlink '$st/lib/modules/5.10.70')\" = ../../usr/lib/nijika/kmod/5.10.70 ] && [ ! -e '$st/etc/modules.d' ]"
		fi
	fi
}

# logrelay (stock syslog -> logd): the filter, built for the host
logrelay_tests() {
	local libc="$TOP/build/stage/rtk/lib/libc-2.30.so"
	if [ -f "$libc" ]; then
		check "stock libc: syslog to /var/slg, no /dev/log left" sh -c "
			[ \$(grep -c -a -o '/var/slg' '$libc') -eq 1 ] && ! grep -q -a '/dev/log' '$libc'"
	else
		skp "stock libc patch" "no staged rootfs"
	fi
	if ! command -v gcc >/dev/null || [ -z "$PY" ]; then
		skp "logrelay filter" "no gcc or python3"
		return
	fi
	gcc -O2 -Wall -Werror -o "$W/logrelay" "$TOP/package/rtk-vendor/src/logrelay.c" 2>"$W/gcc.err" ||
		{ bad "logrelay compiles" "$(cat "$W/gcc.err")"; return; }
	mkdir -p "$W/lr"
	check "logrelay: notice and up pass (stock slogd -l 5), info/debug dropped" sh -c "
		[ \"\$('$PY' -I '$TOP/tests/logrelay_test.py' '$W/logrelay' '$W/lr' | tr '\\n' ' ')\" = 'user.notice user.err local0.notice no header ' ]"
}

# ------------------------------------- scripts run by the stock busybox

# fwu.sh (factory installer, run by the stock firmware) and the /rtk/bin
# wrappers/placeholders run under the stock busybox 1.22 ash, which lacks
# things the host shell and OpenWrt's busybox 1.37 have (no `command`
# builtin: `command -v` fails there, silently).
t_stockshell() {
	echo "stockshell (scripts the stock busybox 1.22 ash runs, via qemu)"
	local R="$TOP/build/stage/rtk" f errs=""
	if ! command -v qemu-aarch64-static >/dev/null || [ ! -x "$R/bin/busybox" ]; then
		skp "stock busybox" "no qemu-aarch64-static or stock tree (./build.sh assemble)"
		return
	fi
	sbb() { qemu-aarch64-static -L "$R" "$R/bin/busybox" "$@"; }
	for f in "$TOP/firmware/fwu.sh" "$TOP"/package/rtk-vendor/files/rtk/bin/* \
		"$TOP/package/rtk-vendor/files/rtk/etc/nijika/rcS"; do
		sbb sh -n "$f" 2>/dev/null || errs="$errs ${f#$TOP/}"
	done
	[ -z "$errs" ] && ok "every script parses under the stock ash" || bad "stock ash syntax" "$errs"
	check "no 'command -v' (busybox 1.22 has no 'command' builtin)" sh -c "
		! grep -nE '(^|[^A-Za-z_])command -[vV]' '$TOP/firmware/fwu.sh' $TOP/package/rtk-vendor/files/rtk/bin/*"
	# fwu.sh phy_ids with a diag that answers like the A1 switch
	{
		echo 'diag() { case "$5/$9" in [0-3]/2) v=001C ;; [0-3]/3) v=CAC4 ;; *) v=FFFF ;; esac'
		echo '	echo "Port $5 Page 0 Register $9: 0x$v"; }'
		sed -n '/^phy_ids() {/,/^}/p' "$TOP/firmware/fwu.sh"
		echo 'echo "[$(phy_ids)]"'
	} > "$W/phy.sh"
	check "hostapd wrapper's colour arithmetic works in the stock ash (hex)" sh -c "
		[ \"\$(qemu-aarch64-static -L '$R' '$R/bin/busybox' sh -c 'last=2f; echo \$(( 0x\$last % 63 + 1 ))')\" = 48 ]"
	# hostapd wrapper, Superchannel on a fixed 5 GHz channel
	mkdir -p "$W/sc/sw" "$W/sc/proc/wlan0"
	printf 'chplan:0x76\n' > "$W/sc/proc/wlan0/chan_plan"
	printf '%s\n' 'interface=wlan0' 'channel=177' > "$W/sc/hostapd.conf.wlan0"
	: > "$W/sc/sw/superchannel.wlan0"
	printf '#!/bin/sh\n' > "$W/sc/real"; chmod +x "$W/sc/real"
	sed -e "s|^REAL=.*|REAL=$W/sc/real|" -e "s|^SW=.*|SW=$W/sc/sw|" -e "s|^PROC=.*|PROC=$W/sc/proc|" \
		"$TOP/package/rtk-vendor/files/rtk/bin/hostapd" > "$W/sc/hostapd"
	check "hostapd wrapper sets the Superchannel plan under the stock ash" sh -c "
		qemu-aarch64-static -L '$R' '$R/bin/busybox' sh '$W/sc/hostapd' '$W/sc/hostapd.conf.wlan0' -B &&
		grep -qx 0x1B '$W/sc/proc/wlan0/chan_plan' && grep -qx 0x76 '$W/sc/sw/chplan.wlan0'"
	check "fwu.sh reads the A1 PHY IDs under the stock ash" sh -c "
		[ \"\$(qemu-aarch64-static -L '$R' '$R/bin/busybox' sh '$W/phy.sh')\" = '[001ccac4 001ccac4 001ccac4 001ccac4 ffffffff ffffffff ffffffff]' ]"
	# dnsmasq wrapper with DoH on: the ISP domain list under the stock tools
	local V="$W/sdns"
	mkdir -p "$V/nijika"
	printf '#!/bin/sh\n:\n' > "$V/real"; chmod +x "$V/real"
	sed -e "s|^REAL=.*|REAL=$V/real|" -e "s|/var/nijika|$V/nijika|g" -e "s|pidof dnsproxy|pidof nijika-test-none|" \
		"$TOP/package/rtk-vendor/files/rtk/bin/dnsmasq" > "$V/wrapper"
	printf '%s\n' 'local=/wpad.dlinkrouter.local./' 'server=202.188.18.188@175.140.7.54' \
		'server=/ims.tm.com.my/192.0.2.1@10.198.82.51' 'local=/ims.tm.com.my/' > "$V/dnsmasq.conf"
	echo 5054 > "$V/nijika/doh"
	sbb sh "$V/wrapper" -C "$V/dnsmasq.conf" >/dev/null 2>&1
	check "dnsmasq wrapper lists the ISP domains under the stock busybox (no sort)" sh -c "
		[ \"\$(tr '\\n' ' ' < '$V/nijika/dns-split')\" = 'wpad.dlinkrouter.local ims.tm.com.my ' ] &&
		grep -qx port=5054 '$V/dnsmasq.conf'"
	# without -p the stock miniupnpd stops after reading its options (usage),
	# before it opens any socket
	check "stock miniupnpd reads etc/miniupnpd.conf without a parse error" sh -c "
		o=\$(timeout 5 qemu-aarch64-static -L '$R' '$R/bin/miniupnpd' -d -i lo -a 127.0.0.1 \
			-f '$TOP/package/rtk-vendor/files/rtk/etc/miniupnpd.conf' 2>&1)
		case \"\$o\" in *'parsing error'*|*'Error reading'*) exit 1 ;; *Usage:*) ;; *) exit 1 ;; esac"
}

# ------------------------------------------------ preinit boot-env hook

t_bootenv() {
	echo "bootenv (U-Boot A/B bookkeeping)"
	local D="$W/be"
	mkdir -p "$D"
	cat > "$D/nv" <<EOF
#!/bin/sh
case "\$1" in
	getenv) grep "^\$2=" "$D/env" ;;
	setenv) grep -v "^\$2=" "$D/env" > "$D/env.n"; echo "\$2=\$3" >> "$D/env.n"; mv "$D/env.n" "$D/env"; echo "\$2=\$3" >> "$D/writes" ;;
esac
EOF
	chmod +x "$D/nv"
	sed -e "s|/usr/libexec/rtk/glibc /rtk/bin/nv|$D/nv|" -e "s|-x /rtk/bin/nv|-x $D/nv|" \
		-e "s|/proc/cmdline|$D/cmdline|" -e "s|mkdir -p /var/run|:|" \
		"$TOP/package/nijika-base/files/lib/preinit/03_nijika_bootenv" > "$D/hook"
	be() { # cmdline env... -> writes
		echo "$1" > "$D/cmdline"; shift
		printf '%s\n' "$@" > "$D/env"; : > "$D/writes"
		"$BB" sh -c "boot_hook_add() { :; }; . '$D/hook'; nijika_bootenv" >/dev/null 2>&1
		tr '\n' ' ' < "$D/writes"
	}
	check "trial of bank 0 not saved by U-Boot: tryactive=2, active=0" sh -c \
		"[ \"$(be 'root=31:8 x' sw_active=1 sw_commit=1 sw_tryactive=0)\" = 'sw_tryactive=2 sw_active=0 ' ]"
	check "committed bank 0: nothing written" sh -c \
		"[ -z \"$(be 'root=31:8 x' sw_active=0 sw_commit=0 sw_tryactive=2)\" ]"
	check "manual boot while another trial is pending: only active fixed" sh -c \
		"[ \"$(be 'root=31:8 x' sw_active=1 sw_commit=1 sw_tryactive=1)\" = 'sw_active=0 ' ]"
	check "no root= on the command line: nothing written" sh -c \
		"[ -z \"$(be 'console=ttyS0' sw_active=1 sw_commit=1 sw_tryactive=0)\" ]"

	# 75_nijika_rootfs_data: the overlay volume's device node before mount_root
	mkdir -p "$D/sys/ubi0_120" "$D/dev"
	echo 250:121 > "$D/sys/ubi0_120/dev"
	sed -e "s|/sys/class/ubi|$D/sys|g" -e "s|/dev/ubi0_|$D/dev/ubi0_|g" \
		"$TOP/package/nijika-base/files/lib/preinit/75_nijika_rootfs_data" > "$D/hook75"
	node() { "$BB" sh -c "boot_hook_add() { :; }; mknod() { echo \"\$*\" >> '$D/mknod'; }; . '$D/hook75'; nijika_ubi_node 120" >/dev/null 2>&1; cat "$D/mknod" 2>/dev/null; }
	rm -f "$D/mknod"
	check "overlay device node missing (first boot): created from sysfs" sh -c "[ \"$(node)\" = '$D/dev/ubi0_120 c 250 121' ]"
}

# ------------------------------------------------- factory installer dry run

t_fwu() {
	echo "fwu (factory installer, tools/fwu-dryrun.sh)"
	local img s want got tag
	ls "$TOP"/bin/*-factory.bin >/dev/null 2>&1 || { skp "fwu dry run" "no factory image in bin/, run ./build.sh"; return; }
	# every factory image in bin/ (one per device); scenario:expected exit code
	for img in "$TOP"/bin/*-factory.bin; do
		tag=$(basename "$img" | sed -n 's/.*-\(dlink_.*\)-factory\.bin$/\1/p')
		for s in 1:0 2:0 3:1 4:1 5:1 6:1 7:0 8:1 9:1 10:1 11:0 12:0 13:1 14:0 15:0 16:1; do
			want=${s#*:}
			got=$("$TOP/tools/fwu-dryrun.sh" "$img" "${s%%:*}" 2>&1 | sed -n 's/^ exit code \([0-9]*\),.*/\1/p')
			title=$("$TOP/tools/fwu-dryrun.sh" "$img" "${s%%:*}" 2>&1 | sed -n "s/^ \(${s%%:*}\. .*\)/\1/p")
			[ "$got" = "$want" ] && ok "$tag: $title -> exit $got" || bad "$tag: $title" "exit '$got', expected $want"
		done
	done
}

# ------------------------------------------------------------------ banner

t_banner() {
	echo "banner"
	local out pv="$TOP/tools/banner-preview.sh"
	out=$(REV=r7 NODATA=1 ANIMATE=never COLOR=none sh "$pv" 2>&1)
	check "layout: centred logo, 'ft. <model>' under the tagline, links" sh -c '
		printf "%s\n" "$1" | grep -qx "        |    |  |__|__|__|  |--.---.-.|  |  |  |.----.|  |_" &&
		printf "%s\n" "$1" | grep -qx "                                            ft. DPN-FX3060V (A1)" &&
		printf "%s\n" "$1" | grep -qx " Homepage    : https://openpon.org/" &&
		printf "%s\n" "$1" | grep -qx " GitHub      : https://github.com/PururinCollective" &&
		printf "%s\n" "$1" | grep -q "PON status pending  |  RX n/a  |  TX n/a"' _ "$out"
	out=$(STATE=O5 RX=-16.27 TX=2.73 ANIMATE=never COLOR=truecolor sh "$pv" 2>&1)
	check "live light: both rules red" sh -c '
		[ $(printf "%s\n" "$1" | grep -E "TX 1310|RX 1490" | grep -c "38;2;210;48;48m") -eq 2 ]' _ "$out"
	out=$(STATE=O1.1 LOS=1 RX=-inf TX=-inf ANIMATE=never COLOR=truecolor sh "$pv" 2>&1)
	check "no fibre: rules grey, LOS and no light" sh -c '
		[ $(printf "%s\n" "$1" | grep -E "TX 1310|RX 1490" | grep -c "38;2;210;48;48m") -eq 0 ] &&
		printf "%s" "$1" | grep -q "no signal (LOS)" && printf "%s" "$1" | grep -q "no light"' _ "$out"
	out=$(STATE=O5 RX=-16.27 TX=2.73 ANIMATE=always COLOR=256 SLEEP="printf @" sh "$pv" 2>&1)
	check "animation: 36 frames, cursor shown again at the end" sh -c '
		[ $(printf "%s" "$1" | tr -cd @ | wc -c) -eq 35 ] && printf "%s" "$1" | grep -q "?25h"' _ "$out"
}

# ------------------------------------------------------------------- theme

t_theme() {
	echo "theme"
	local P="$TOP/package/luci-theme-footstrap" D="$W/theme"
	local U="$TOP/package/nijika-base/files/etc/uci-defaults/30_luci-theme-default"
	mkdir -p "$D"
	# uci-defaults against a key=value store: start state -> final mediaurlbase
	defaults() {
		printf '%s\n' "$@" > "$D/uci"
		"$BB" sh -c "
			uci() {
				[ \"\$1\" = -q ] && shift
				case \"\$1\" in
					get) grep \"^\$2=\" '$D/uci' | cut -d= -f2- | grep . ;;
					set) echo \"\$2\" >> '$D/uci' ;;
					delete) sed -i \"/^\$2=/d\" '$D/uci' ;;
					commit) ;;
				esac
			}
			. '$U'" >/dev/null 2>&1
		grep '^luci.main.mediaurlbase=' "$D/uci" | tail -n 1 | cut -d= -f2-
	}
	check "first boot: Footstrap made the default" sh -c '
		[ "$1" = /luci-static/footstrap ]' _ \
		"$(defaults luci.main.mediaurlbase=/luci-static/bootstrap luci.themes.Bootstrap=/luci-static/bootstrap)"
	check "theme selected later is kept at the next upgrade" sh -c '
		[ "$1" = /luci-static/bootstrap ]' _ \
		"$(defaults luci.main.mediaurlbase=/luci-static/bootstrap luci.themes.Footstrap=/luci-static/footstrap)"
	check "upgrade from an image with Perfect: moved to Footstrap, Perfect removed" sh -c '
		[ "$1" = /luci-static/footstrap ] && ! grep -q "^luci.themes.Perfect=" "$2"' _ \
		"$(defaults luci.main.mediaurlbase=/luci-static/perfect luci.themes.Perfect=/luci-static/perfect)" "$D/uci"
	check "upgrade from an image with Perfect, Bootstrap selected: kept, Perfect removed" sh -c '
		[ "$1" = /luci-static/bootstrap ] && ! grep -q "^luci.themes.Perfect=" "$2"' _ \
		"$(defaults luci.main.mediaurlbase=/luci-static/bootstrap luci.themes.Perfect=/luci-static/perfect)" "$D/uci"
	check "the default runs after Bootstrap sets itself and before Footstrap registers" sh -c '
		[ "$(printf "%s\n" 30_luci-theme-footstrap "$(basename "$1")" 30_luci-theme-bootstrap | LC_ALL=C sort | tr "\n" " ")" = \
		  "30_luci-theme-bootstrap 30_luci-theme-default 30_luci-theme-footstrap " ] &&
		[ -f "$2/root/etc/uci-defaults/30_luci-theme-footstrap" ]' _ "$U" "$P"
	check "stylesheet built from styles/, files the templates reference exist" sh -c '
		sh "$1/build-css.sh" "$2/cascade.css" >/dev/null && grep -q "\.fs-login" "$2/cascade.css" || exit 1
		cd "$1/htdocs/luci-static/footstrap" || exit 1
		for f in $(sed -n "s|.*{{ media }}/\([^\"?]*\).*|\1|p" "$1"/ucode/template/themes/footstrap/partials/head.ut); do
			case "$f" in cascade.css|fonts/*) continue ;; esac	# generated, /etc/footstrap
			[ -f "$f" ] || { echo "missing $f"; exit 1; }
		done' _ "$P" "$D"
	check "version of build.conf can be stamped, vendored theme not edited for the notice" sh -c '
		grep -q "^: \"\${FOOTSTRAP_VERSION:=[0-9]" "$2/build.conf" &&
		grep -q "const FS_VERSION = " "$1/htdocs/luci-static/resources/fs-version.js" &&
		! grep -rq -e NIJIKA_NOTICE -e nijika-notice "$1/ucode"' _ "$P" "$TOP"
	if [ -d "$TOP/build/stage/www/luci-static/footstrap" ]; then
		check "Footstrap and the Bootstrap fallback are in the built image" sh -c '
			for f in www/luci-static/footstrap/cascade.css www/luci-static/resources/menu-footstrap.js \
				usr/share/ucode/luci/template/themes/footstrap/sysauth.ut \
				www/luci-static/bootstrap/cascade.css www/luci-static/resources/menu-bootstrap.js; do
				[ -f "$1/$f" ] || { echo "missing /$f"; exit 1; }
			done' _ "$TOP/build/stage"
	else
		skp "Footstrap and Bootstrap files in the built image" "no build/stage"
	fi
}

# ------------------------------------------------------------------- ddns

t_ddns() {
	echo "ddns (address check, providers, secrets off the command line)"
	[ -n "$PY" ] || { skp "ddns" "no python3 (fake jsonfilter)"; return; }
	local D="$W/ddns" st hp
	mkdir -p "$D/bin" "$D/state"
	# fakes: curl answers from $D/resp (glob|code|body) and logs its
	# arguments and the config it got on stdin; ip, logger, jsonfilter
	cat > "$D/bin/curl" <<CURL
#!/bin/sh
cfg=
case " \$* " in *" -K - "*) cfg=\$(cat) ;; esac
url=\$(printf '%s\n' "\$cfg" | sed -n 's/^url = "\(.*\)"\$/\1/p' | tail -n 1)
[ -n "\$url" ] || for a in "\$@"; do url=\$a; done
{ printf 'ARGS %s\n' "\$*"; printf '%s\n' "\$cfg" | sed 's/^/CFG /'; printf 'URL %s\n' "\$url"; } >> "$D/curl.log"
code=000 body=
while IFS='|' read -r pat c b; do
	case "\$url" in \$pat) code=\$c body=\$b; break ;; esac
done < "$D/resp"
w=0; case " \$* " in *" -w "*) w=1 ;; esac
if [ "\$code" = 000 ]; then echo 'curl: (6) Could not resolve host: mock' >&2; [ \$w = 1 ] && printf '\n000'; exit 6; fi
case " \$* " in *" -fsS "*) [ "\$code" -ge 400 ] && exit 22 ;; esac
printf '%s' "\$body"
[ \$w = 1 ] && printf '\n%s' "\$code"
exit 0
CURL
	cat > "$D/bin/ip" <<IP
#!/bin/sh
case "\$*" in
	"-4 route show default") cat "$D/route" 2>/dev/null ;;
	"-4 -o addr show dev "*) cat "$D/addr.\$6" 2>/dev/null ;;
esac
IP
	printf '#!/bin/sh\necho "$*" >> %s/log\n' "$D" > "$D/bin/logger"
	cat > "$D/bin/jsonfilter" <<'JF'
#!/usr/bin/env python3
import json, re, sys
a = sys.argv[1:]
s = a[a.index('-s') + 1]
e = a[a.index('-e') + 1]
try:
    v = json.loads(s)
    for key, idx in re.findall(r'\.(\w+)|\[(\d+)\]', e[1:]):
        v = v[int(idx)] if idx else v[key]
except Exception:
    sys.exit(1)
print('true' if v is True else 'false' if v is False else v)
JF
	chmod +x "$D/bin/curl" "$D/bin/ip" "$D/bin/logger" "$D/bin/jsonfilter"
	# config_* over a shell file of CFG_<section>_<option>=... lines
	cat > "$D/functions.sh" <<FN
config_load() { . "$D/cfg"; }
config_get() { eval "\$1=\\\${CFG_\${2}_\${3}-\\\$4}"; }
config_get_bool() { local _v; config_get _v "\$2" "\$3" "\$4"; case "\$_v" in 1|on|true|yes|enabled) _v=1 ;; *) _v=0 ;; esac; eval "\$1=\\\$_v"; }
config_foreach() { local _s _l; eval "_l=\\\$CFG_SECTIONS_\$2"; for _s in \$_l; do "\$1" "\$_s"; done; }
# busybox sh would run its own ip and logger applets
ip() { "$D/bin/ip" "\$@"; }
logger() { "$D/bin/logger" "\$@"; }
FN
	sed -e "s|^\. /lib/functions.sh|. $D/functions.sh|" -e "s|^STATE=.*|STATE=$D/state|" \
		"$TOP/package/nijika/files/usr/libexec/nijika/ddns" > "$D/ddns"
	ddns() { PATH="$D/bin:$PATH" "$BB" sh "$D/ddns" "$@"; }
	fresh() { rm -f "$D"/state/* "$D/curl.log" "$D/log"; }
	cfg() { printf '%s\n' "$@" > "$D/cfg"; }
	resp() { printf '%s\n' "$@" > "$D/resp"; }

	# address classes
	sed -n -e '/^IP4_RE=/p' -e '/^ip4_num() {/,/^}/p' -e '/^ip4_kind() {/,/^}/p' "$D/ddns" > "$D/kind.sh"
	st=$(for a in 100.64.0.1 100.127.255.254 100.128.0.1 10.1.2.3 172.31.0.1 172.32.0.1 192.168.1.1 \
		192.0.2.5 192.0.0.2 198.18.0.1 198.51.100.23 203.0.113.9 224.0.0.1 255.255.255.255 0.1.2.3 \
		127.0.0.1 169.254.1.1 8.8.8.8 1.2.3.4; do
		"$BB" sh -c '. "$1"; ip4_kind "$2"' sh "$D/kind.sh" "$a"; done | tr '\n' ' ')
	check "address classes: CGNAT, private, reserved (TEST-NETs, DS-Lite 192.0.0.2, multicast), public" \
		[ "$st" = 'cgnat cgnat public private private public private reserved reserved reserved reserved reserved reserved reserved reserved reserved reserved public public ' ]

	# public WAN: its own address, nothing asked
	echo 'default via 5.6.7.1 dev ppp0 proto static' > "$D/route"
	echo '5: ppp0    inet 5.6.7.8 peer 5.6.7.1/32 scope global ppp0' > "$D/addr.ppp0"
	resp; cfg; fresh
	st=$(ddns ip)
	check "public WAN address (ppp0): published as is, no lookup" sh -c "
		echo '$st' | grep -qx kind=public && echo '$st' | grep -qx ip=5.6.7.8 &&
		echo '$st' | grep -qx source=wan && echo '$st' | grep -qx wan=ppp0 && [ ! -s '$D/curl.log' ]"

	# CGNAT: the address the internet sees, the first public answer counts
	echo '5: ppp0    inet 100.70.12.34 peer 100.64.0.1/32 scope global ppp0' > "$D/addr.ppp0"
	resp 'http://ip1.dynupdate.no-ip.com/|200|10.0.0.9' 'https://api.ipify.org/|200|1.2.3.4'
	fresh
	st=$(ddns ip)
	check "CGNAT (100.64.0.0/10): looked up, a private answer skipped, the next used" sh -c "
		echo '$st' | grep -qx kind=cgnat && echo '$st' | grep -qx ip=1.2.3.4 &&
		echo '$st' | grep -qx wan_ip=100.70.12.34 && echo '$st' | grep -qx source=https://api.ipify.org/"
	check "CGNAT: warning in the log, recommends IPv6" sh -c "grep -q 'carrier-grade NAT' '$D/log' && grep -q IPv6 '$D/log'"
	rm -f "$D/state/status"
	echo 'default via 192.168.1.1 dev nas0_1' > "$D/route"
	echo '7: nas0_1    inet 192.168.1.20/24 brd 192.168.1.255 scope global nas0_1' > "$D/addr.nas0_1"
	st=$(ddns ip)
	check "private WAN address (a router in front): looked up, warned" sh -c "
		echo '$st' | grep -qx kind=private && echo '$st' | grep -qx ip=1.2.3.4 && grep -q 'not a public address' '$D/log'"
	echo 'default via 100.64.0.1 dev ppp0 proto static' > "$D/route"
	resp; rm -f "$D/state/status" "$D/state/lookup"
	st=$(ddns ip)
	check "no lookup service answers: nothing to publish, lookup_error" sh -c "
		echo '$st' | grep -qx ip= && echo '$st' | grep -qx lookup_error=1"

	# DynDNS v2 (No-IP): the credentials go in curl's config on stdin
	resp 'https://api.ipify.org/|200|1.2.3.4' \
		'https://dynupdate.no-ip.com/nic/update?hostname=home.example.net&myip=1.2.3.4|200|good 1.2.3.4'
	cfg 'CFG_SECTIONS_ddns_host=h1' 'CFG_h1_provider=noip' 'CFG_h1_hostname=home.example.net' \
		'CFG_h1_username=user1' "CFG_h1_password='s3\"cr\\et'"
	fresh; ddns update
	check "No-IP: updated (good), address kept" sh -c "cat '$D'/state/h.* | grep -qx result=good && cat '$D'/state/h.* | grep -qx ip=1.2.3.4"
	check "No-IP: user name and password only in curl's stdin config, quoted" sh -c "
		grep -qF 'CFG user = \"user1:s3\\\"cr\\\\et\"' '$D/curl.log' && ! grep '^ARGS' '$D/curl.log' | grep -q -e user1 -e s3"
	ddns update
	check "unchanged address: not sent again, the lookup reused (check_interval)" sh -c "
		[ \$(grep -c '^URL https://dynupdate' '$D/curl.log') -eq 1 ] && [ \$(grep -c '^URL https://api.ipify' '$D/curl.log') -eq 1 ]"
	ddns update -f
	check "update -f: sent again, the address asked again" sh -c "
		[ \$(grep -c '^URL https://dynupdate' '$D/curl.log') -eq 2 ] && [ \$(grep -c '^URL https://api.ipify' '$D/curl.log') -eq 2 ]"

	# a permanent error stops the entry until its settings change
	sed -i 's/|good 1.2.3.4$/|badauth/' "$D/resp"
	echo "CFG_h1_password=other" >> "$D/cfg"
	fresh; ddns update; ddns update
	check "badauth: failed, not retried by itself" sh -c "
		cat '$D'/state/h.* | grep -qx result=failed && [ \$(grep -c '^URL https://dynupdate' '$D/curl.log') -eq 1 ] && grep -q badauth '$D/log'"
	ddns update -f
	check "badauth: update -f tries again" sh -c "[ \$(grep -c '^URL https://dynupdate' '$D/curl.log') -eq 2 ]"

	# a temporary error waits for its retry time
	resp 'https://api.ipify.org/|200|1.2.3.4'
	cfg 'CFG_SECTIONS_ddns_host=h1' 'CFG_h1_provider=dynu' 'CFG_h1_hostname=a.example.net' 'CFG_h1_username=u' 'CFG_h1_password=p'
	fresh; ddns update; ddns update
	check "no connection: error with a retry time, not repeated every minute" sh -c "
		cat '$D'/state/h.* | grep -qx result=error && cat '$D'/state/h.* | grep -q '^next=[0-9]' &&
		[ \$(grep -c '^URL https://api.dynu.com' '$D/curl.log') -eq 1 ]"

	# freedns.afraid.org: the pasted update URL, the address added
	resp 'https://api.ipify.org/|200|1.2.3.4' \
		'https://freedns.afraid.org/dynamic/update.php?AbC123xyz=&address=1.2.3.4|200|ERROR: Address 1.2.3.4 has not changed.'
	cfg 'CFG_SECTIONS_ddns_host=h1' 'CFG_h1_provider=afraid' "CFG_h1_url='https://freedns.afraid.org/dynamic/update.php?AbC123xyz=&foo=1'"
	fresh; ddns update
	check "freedns.afraid.org URL: its token, the address added; 'has not changed' = up to date" sh -c "
		cat '$D'/state/h.* | grep -qx result=nochg && ! grep '^ARGS' '$D/curl.log' | grep -q AbC123"
	cfg 'CFG_SECTIONS_ddns_host=h1' 'CFG_h1_provider=afraid' "CFG_h1_url='https://example.com/x?y'"
	fresh; ddns update
	check "freedns.afraid.org: another site's URL refused, not fetched" sh -c "
		cat '$D'/state/h.* | grep -qx result=failed && ! grep -q '^URL https://example.com' '$D/curl.log'"

	# Cloudflare, global API key: the zone id once, PATCH only what differs
	resp 'https://api.ipify.org/|200|1.2.3.4' \
		'*/client/v4/zones?name=example.org|200|{"success":true,"result":[{"id":"0123abcd"}]}' \
		'*/zones/0123abcd/dns_records?type=A&name=www.example.org|200|{"success":true,"result":[{"id":"aa11","content":"1.2.3.4"}]}' \
		'*/zones/0123abcd/dns_records?type=A&name=missing.example.org|200|{"success":true,"result":[]}' \
		'*/zones/0123abcd/dns_records?type=A&name=example.org|200|{"success":true,"result":[{"id":"bb22","content":"192.0.2.1"}]}' \
		'*/zones/0123abcd/dns_records/bb22|200|{"success":true,"result":{"id":"bb22"}}' \
		'*/zones?name=bad.example|403|{"success":false,"errors":[{"code":10000,"message":"Authentication error"}]}'
	cfg 'CFG_SECTIONS_ddns_host=h1' 'CFG_h1_provider=cloudflare' "CFG_h1_hostname='www, @'" \
		'CFG_h1_zone=example.org' 'CFG_h1_email=me@example.org' 'CFG_h1_api_key=KEY123'
	fresh; ddns update
	check "Cloudflare: the changed record patched, the up-to-date one left" sh -c "
		[ \$(grep -c '^URL .*/dns_records/bb22\$' '$D/curl.log') -eq 1 ] && ! grep -q '^URL .*/dns_records/aa11' '$D/curl.log' &&
		grep '^ARGS' '$D/curl.log' | grep -q -- '-X PATCH' && grep -qF '{\"content\":\"1.2.3.4\"}' '$D/curl.log' &&
		cat '$D'/state/h.* | grep -qx result=good && cat '$D'/state/h.* | grep -qx zone_id=0123abcd"
	check "Cloudflare: e-mail and key as headers in curl's stdin config only" sh -c "
		grep -qF 'CFG header = \"X-Auth-Email: me@example.org\"' '$D/curl.log' &&
		grep -qF 'CFG header = \"X-Auth-Key: KEY123\"' '$D/curl.log' && ! grep '^ARGS' '$D/curl.log' | grep -q -e KEY123 -e me@"
	ddns update -f
	check "Cloudflare: the zone id reused" sh -c "[ \$(grep -c '^URL .*/zones?name=example.org' '$D/curl.log') -eq 1 ]"
	cfg 'CFG_SECTIONS_ddns_host=h1' 'CFG_h1_provider=cloudflare' 'CFG_h1_hostname=missing.example.org' \
		'CFG_h1_zone=example.org' 'CFG_h1_api_key=TOK456'
	fresh; ddns update
	check "Cloudflare API token: Bearer header; a missing A record reported, not created" sh -c "
		grep -qF 'CFG header = \"Authorization: Bearer TOK456\"' '$D/curl.log' &&
		cat '$D'/state/h.* | grep -qx result=failed && cat '$D'/state/h.* | grep -q 'no A record' &&
		! grep '^ARGS' '$D/curl.log' | grep -q -e PATCH -e POST"
	cfg 'CFG_SECTIONS_ddns_host=h1' 'CFG_h1_provider=cloudflare' 'CFG_h1_hostname=x' 'CFG_h1_zone=bad.example' 'CFG_h1_api_key=nope'
	fresh; ddns update
	check "Cloudflare: an authentication error is permanent, with the API's message" sh -c "
		cat '$D'/state/h.* | grep -qx result=failed && cat '$D'/state/h.* | grep -q 'Authentication error'"

	# GnuDIP: challenge, then the salted MD5 of the password
	resp 'https://api.ipify.org/|200|1.2.3.4' \
		'http://gnudip.example.net/gnudip/cgi-bin/gdipupdt.cgi?salt=*|200|<meta name="retc" content="0">' \
		'http://gnudip.example.net/gnudip/cgi-bin/gdipupdt.cgi|200|<meta name="salt" content="abc"><meta name="time" content="99"><meta name="sign" content="f00">'
	cfg 'CFG_SECTIONS_ddns_host=h1' 'CFG_h1_provider=gnudip' 'CFG_h1_hostname=me.dyn.example.net' \
		'CFG_h1_username=me' 'CFG_h1_password=pw' 'CFG_h1_server=gnudip.example.net'
	fresh; ddns update
	hp=$(printf '%s.abc' "$(printf pw | md5sum | cut -d ' ' -f 1)" | md5sum | cut -d ' ' -f 1)
	check "GnuDIP: salted password hash, user name and domain split" sh -c "
		grep -q '^URL .*salt=abc&time=99&sign=f00&user=me&pass=$hp&domn=dyn.example.net&reqc=0&addr=1.2.3.4' '$D/curl.log' &&
		cat '$D'/state/h.* | grep -qx result=good"

	# disabled entries, invalid names
	cfg 'CFG_SECTIONS_ddns_host="h1 h2"' 'CFG_h1_provider=noip' 'CFG_h1_hostname=a.example.net' 'CFG_h1_enabled=0' \
		'CFG_h1_username=u' 'CFG_h1_password=p' 'CFG_h2_provider=noip' "CFG_h2_hostname='bad\$(id).example.net'" \
		'CFG_h2_username=u' 'CFG_h2_password=p'
	fresh; ddns update
	check "a disabled entry skipped, an invalid host name never sent" sh -c "
		! grep -q '^URL https://dynupdate' '$D/curl.log' && cat '$D'/state/h.* | grep -q 'invalid host name'"

	# the stock client stays off
	sed "s|^logger|'$D/bin/logger'|" "$TOP/package/rtk-vendor/files/rtk/bin/updatedd" > "$D/updatedd"
	check "stock updatedd wrapper: exits without starting the stock client" sh -c "
		'$BB' sh '$D/updatedd' -- noip u:p host && grep -q 'not started' '$D/log' &&
		! grep -q '^[^#]*exec' '$TOP/package/rtk-vendor/files/rtk/bin/updatedd'"

	# ddns status: JSON through the router's jshn (busybox, jshn under qemu)
	local R="$TOP/build/stage"
	if command -v qemu-aarch64-static >/dev/null && [ -f "$R/usr/share/libubox/jshn.sh" ] && [ -x "$R/usr/bin/jshn" ]; then
		sed -e "s|/usr/share/libubox/jshn.sh|$R/usr/share/libubox/jshn.sh|" \
			-e "s|/usr/lib/nijika/common.sh|$LIB/common.sh|" "$D/ddns" > "$D/ddns.status"
		cfg 'CFG_SECTIONS_ddns_host="h1 h2"' 'CFG_h1_provider=noip' 'CFG_h1_hostname=a.example.net' \
			'CFG_h2_provider=cloudflare' 'CFG_h2_hostname=x'
		QEMU_LD_PREFIX="$R" PATH="$D/bin:$PATH:$R/usr/bin" qemu-aarch64-static -L "$R" "$R/bin/busybox" sh \
			"$D/ddns.status" status > "$D/status.json" 2>/dev/null
		pyjson "ddns status: JSON with the address check and every entry (router busybox + jshn)" "$D/status.json" \
			"d['kind'] == 'cgnat' and d['ip'] == '1.2.3.4' and set(d['hosts']) == {'h1', 'h2'} and d['running'] is False and d['stock'] == []"
	else
		skp "ddns status JSON" "no qemu-aarch64-static or build/stage"
	fi

	pyjson "menu: Services > DDNS after VoIP" "$TOP/package/luci-app-nijika/root/usr/share/luci/menu.d/luci-app-nijika.json" \
		"d['admin/services/ddns']['action']['path'] == 'nijika/ddns' and d['admin/services/ddns']['order'] > d['admin/services/voip']['order']"
	pyjson "ACL: ddns_status to read, ddns_update to write" "$TOP/package/luci-app-nijika/root/usr/share/rpcd/acl.d/luci-app-nijika.json" \
		"'ddns_status' in d['luci-app-nijika']['read']['ubus']['nijika'] and 'ddns_update' in d['luci-app-nijika']['write']['ubus']['nijika']"
}

# -------------------------------------------------------------- wireguard

t_wireguard() {
	echo "wireguard (wg0 config, routes, stock firewall rules, client configuration)"
	local D="$W/wg" out
	mkdir -p "$D/bin" "$D/state" "$D/kmod/5.10.70" "$D/sys/module" "$D/sys/class/net" "$D/rtk/proc/self"
	printf '%s\n' libchacha chacha-neon poly1305-neon libchacha20poly1305 libcurve25519-generic \
		libcurve25519 libblake2s-generic libblake2s wireguard > "$D/kmod/5.10.70/wireguard.load"
	# every module built (CAKE too): not what WireGuard loads
	{ echo sch_cake; cat "$D/kmod/5.10.70/wireguard.load"; } > "$D/kmod/5.10.70/modules.load"
	mkdir -p "$D/sys/module/libchacha"	# already loaded: skipped
	# stock iptables in the chroot: rules kept in a file, -C/-I/-D on it
	cat > "$D/bin/rtkrun" <<RUN
#!/bin/sh
t=\${1##*/}; shift
[ "\$1" = -t ] && { tbl=\$2; shift 2; } || tbl=filter
op=\$1 chain=\$2; shift 2
[ "\$op" = -I ] && [ "\$1" = 1 ] && shift
line="\$t \$tbl \$chain \$*"
echo "\$op \$line" >> "$D/fw.log"
case "\$op" in
	-C) grep -qxF "\$line" "$D/rules" 2>/dev/null ;;
	-I) echo "\$line" >> "$D/rules" ;;
	-D) grep -qxF "\$line" "$D/rules" || exit 1
	    awk -v l="\$line" '!d && \$0 == l { d = 1; next } { print }' "$D/rules" > "$D/rules.t"; mv "$D/rules.t" "$D/rules" ;;
esac
RUN
	cat > "$D/bin/wg" <<WG
#!/bin/sh
case "\$1" in
	genkey) echo 'oK8WRRhd5gjB7CtYzS6Nd2l1/9bOkDiGXbFAfmeBnmM=' ;;
	genpsk) echo 'pSkpSkpSkpSkpSkpSkpSkpSkpSkpSkpSkpSkpSkpSkk=' ;;
	pubkey) read -r k; echo "PUB\${k%=}" ;;
	syncconf) cp "\$3" "$D/wg.synced" ;;
	show) printf 'priv\tpub\t51820\toff\n' ;;
esac
WG
	cat > "$D/bin/ddns" <<'DD'
#!/bin/sh
[ "$1" = wan ] && cat "${0%/ddns}/wan"
DD
	chmod +x "$D/bin/rtkrun" "$D/bin/wg" "$D/bin/ddns"
	cat > "$D/functions.sh" <<FN
config_load() { . "$D/cfg"; }
config_get() { eval "\$1=\\\${CFG_\${2}_\${3}-\\\$4}"; }
config_set() { eval "CFG_\$1_\$2=\\\$3"; }
config_get_bool() { local _v; config_get _v "\$2" "\$3" "\$4"; case "\$_v" in 1|on|true|yes|enabled) _v=1 ;; *) _v=0 ;; esac; eval "\$1=\\\$_v"; }
config_foreach() { local _s _l; eval "_l=\\\$CFG_SECTIONS_\$2"; for _s in \$_l; do "\$1" "\$_s"; done; }
# busybox sh would run its own applets
logger() { echo "\$*" >> "$D/log"; }
insmod() { echo "insmod \$*" >> "$D/calls"; mkdir -p "$D/sys/module/\$(basename "\$1" .ko | tr - _)"; }
uname() { echo 5.10.70; }
uci() {
	case "\$*" in
		*"get nijika.wireguard.private_key") echo "\$CFG_wireguard_private_key" ;;
		*"get nijika."*) s=\${*##*nijika.}; eval "echo \\\${CFG_\${s}_type}" ;;
		*) echo "uci \$*" >> "$D/calls" ;;
	esac
}
ip() {
	echo "ip \$*" >> "$D/calls"
	case "\$*" in
		*" rule del "*) return 1 ;;
		"-4 route show default") cat "$D/route" ;;
		"link add dev wg0 type wireguard") mkdir -p "$D/sys/class/net/wg0" ;;
		"link del dev wg0") rm -rf "$D/sys/class/net/wg0" ;;
		"-o addr show dev wg0") cat "$D/wgaddr" 2>/dev/null ;;
		"-4 -o addr show dev br0") echo '3: br0    inet 192.168.0.1/24 brd 192.168.0.255 scope global br0' ;;
		"-6 -o addr show scope global") cat "$D/addr6" 2>/dev/null ;;
	esac
	return 0
}
FN
	sed -e "s|^\. /lib/functions.sh|. $D/functions.sh|" -e "s|^STATE=.*|STATE=$D/state|" \
		-e "s|^KMOD=.*|KMOD=$D/kmod|" -e "s|^RTK_RUN=.*|RTK_RUN=$D/bin/rtkrun|" \
		-e "s|/sys/|$D/sys/|g" -e "s|/rtk/proc/self|$D/rtk/proc/self|" \
		-e "s|/usr/libexec/nijika/ddns|$D/bin/ddns|" -e "s|^LOADING=.*|LOADING=$D/etc/wireguard.loading|" \
		"$TOP/package/nijika/files/usr/libexec/nijika/wireguard" > "$D/wireguard"
	wg0() { PATH="$D/bin:$PATH" "$BB" sh "$D/wireguard" "$@"; }
	cfg() { printf '%s\n' "$@" > "$D/cfg"; }

	echo 'default via 100.64.0.1 dev ppp0 proto static' > "$D/route"
	mkdir -p "$D/sys/class/net/ppp0"; echo 1492 > "$D/sys/class/net/ppp0/mtu"
	printf 'wan=ppp0\nwan_ip=203.0.113.7\nkind=public\n' > "$D/bin/wan"
	cfg 'CFG_wireguard_enabled=1' 'CFG_wireguard_listen_port=51820' 'CFG_wireguard_address=10.7.0.1/24' \
		'CFG_SECTIONS_wireguard_peer="p1 p2 p3 p4"' \
		'CFG_p1_type=wireguard_peer' 'CFG_p1_public_key=PUBphone' 'CFG_p1_private_key=PRIVphone' 'CFG_p1_preshared_key=PSK1' \
		'CFG_p1_allowed_ips="10.7.0.2/32 fd07::2/128"' 'CFG_p1_client_allowed_ips="0.0.0.0/0"' \
		'CFG_p2_type=wireguard_peer' 'CFG_p2_public_key=PUBoffice' 'CFG_p2_allowed_ips="10.7.0.3/32 192.168.50.0/24 0.0.0.0/0"' \
		'CFG_p2_endpoint_host=2001:db8::5' 'CFG_p2_endpoint_port=51821' 'CFG_p2_persistent_keepalive=25' \
		'CFG_p3_type=wireguard_peer' 'CFG_p3_public_key=PUBoff' 'CFG_p3_enabled=0' 'CFG_p3_allowed_ips=10.7.0.9/32' \
		'CFG_p4_type=wireguard_peer' 'CFG_p4_allowed_ips=10.7.0.10/32' \
		'CFG_SECTIONS_ddns_host=d1' 'CFG_d1_provider=cloudflare' "CFG_d1_hostname='@, www'" 'CFG_d1_zone=example.org'
	rm -f "$D/calls" "$D/rules" "$D/fw.log"
	wg0 up
	check "up: a private key is made and stored when none is set" grep -q "uci -q set nijika.wireguard.private_key=" "$D/calls"
	check "up: the load marker is gone once the modules are in" test ! -e "$D/etc/wireguard.loading"
	check "up: modules loaded in wireguard.load order (not CAKE), the loaded one skipped" sh -c "
		[ \"\$(grep '^insmod' '$D/calls' | sed 's|.*/||' | tr '\n' ' ')\" = 'chacha-neon.ko poly1305-neon.ko libchacha20poly1305.ko libcurve25519-generic.ko libcurve25519.ko libblake2s-generic.ko libblake2s.ko wireguard.ko ' ]"
	check "up: wg0 created, MTU from the WAN (PPPoE 1492 - 80), its address set" sh -c "
		grep -qx 'ip link add dev wg0 type wireguard' '$D/calls' && grep -qx 'ip link set dev wg0 mtu 1412 up' '$D/calls' &&
		grep -qx 'ip -4 addr add 10.7.0.1/24 dev wg0' '$D/calls'"
	check "wg config: enabled peers with a key; allowed IPs, IPv6 endpoint in brackets, keepalive" sh -c "
		c='$D/wg.synced'; grep -qx 'ListenPort = 51820' \$c && grep -qx 'PublicKey = PUBphone' \$c &&
		grep -qx 'PresharedKey = PSK1' \$c && grep -qx 'AllowedIPs = 10.7.0.2/32, fd07::2/128' \$c &&
		grep -qx 'Endpoint = \[2001:db8::5\]:51821' \$c && grep -qx 'PersistentKeepalive = 25' \$c &&
		! grep -q PUBoff\$ \$c && [ \$(grep -c '^\[Peer\]' \$c) -eq 2 ] && ! grep -q PRIVphone \$c"
	check "routes: a site's LAN routed to wg0 (rule to the main table), not /32s in the subnet, never a default route" sh -c "
		grep -qx 'ip -4 route replace 192.168.50.0/24 dev wg0' '$D/calls' &&
		grep -qx 'ip -4 rule add to 192.168.50.0/24 lookup main pref 900' '$D/calls' &&
		grep -qx 'ip -4 rule add to 10.7.0.0/24 lookup main pref 900' '$D/calls' &&
		! grep -q 'route replace 10.7.0.3/32' '$D/calls' && ! grep -q 'route replace 0.0.0.0/0' '$D/calls' &&
		grep -qx 'ip -6 route replace fd07::2/128 dev wg0' '$D/calls'"
	check "firewall: UDP port, wg0 in and through (IPv4 and IPv6), NAT of the tunnel subnet out of the WAN" sh -c "
		r='$D/rules'; for t in iptables ip6tables; do
			grep -qx \"\$t filter INPUT -p udp --dport 51820 -j ACCEPT\" \$r && grep -qx \"\$t filter INPUT -i wg0 -j ACCEPT\" \$r &&
			grep -qx \"\$t filter FORWARD -i wg0 -j ACCEPT\" \$r && grep -qx \"\$t filter FORWARD -o wg0 -j ACCEPT\" \$r || exit 1
		done; grep -qx 'iptables nat POSTROUTING -s 10.7.0.0/24 -o ppp0 -j MASQUERADE' \$r && ! grep -q 'ip6tables nat' \$r"
	check "firewall: no extra NAT rule for peers inside the tunnel subnet" sh -c "[ \$(grep -c 'nat POSTROUTING' '$D/rules') -eq 2 ]"
	echo 'CFG_wireguard_private_key=oK8WRRhd5gjB7CtYzS6Nd2l1/9bOkDiGXbFAfmeBnmM=' >> "$D/cfg"
	echo 'CFG_wireguard_listen_port=51999' >> "$D/cfg"
	printf '%s\n' '7: wg0    inet 10.7.0.1/24 scope global wg0' > "$D/wgaddr"
	rm -f "$D/calls"
	wg0 up
	check "up again, new port: the old port's rule removed, the rest kept once" sh -c "
		r='$D/rules'; ! grep -q 'dport 51820' \$r && grep -qx 'iptables filter INPUT -p udp --dport 51999 -j ACCEPT' \$r &&
		[ \$(grep -c 'iptables filter FORWARD -i wg0 -j ACCEPT' \$r) -eq 1 ] && ! grep -q 'addr add' '$D/calls' &&
		! grep -q 'link add' '$D/calls' && ! grep -q '^insmod' '$D/calls' && ! grep -q 'uci -q set' '$D/calls'"
	sort "$D/rules" > "$D/rules.sorted"; : > "$D/rules"
	wg0 firewall
	check "firewall (housekeep): rules the stock startup dropped come back" sh -c "sort '$D/rules' | cmp -s - '$D/rules.sorted'"

	# client configuration
	out=$(wg0 client p1)
	check "client config: own key, /32 and /128 address, DNS = LAN address, router key, DDNS endpoint, keepalive" sh -c "
		echo '$out' | grep -qx 'PrivateKey = PRIVphone' && echo '$out' | grep -qx 'Address = 10.7.0.2/32, fd07::2/128' &&
		echo '$out' | grep -qx 'DNS = 192.168.0.1' && echo '$out' | grep -qx 'PublicKey = PUBoK8WRRhd5gjB7CtYzS6Nd2l1/9bOkDiGXbFAfmeBnmM' &&
		echo '$out' | grep -qx 'AllowedIPs = 0.0.0.0/0' && echo '$out' | grep -qx 'Endpoint = example.org:51999' &&
		echo '$out' | grep -qx 'PresharedKey = PSK1' && echo '$out' | grep -qx 'PersistentKeepalive = 25'"
	check "client config: refused without the peer's private key, and for a bad section name" sh -c "
		! PATH='$D/bin:$PATH' '$BB' sh '$D/wireguard' client p2 >/dev/null 2>&1 &&
		! PATH='$D/bin:$PATH' '$BB' sh '$D/wireguard' client 'p1;id' >/dev/null 2>&1"
	# a /32 tunnel address (peers outside it): their addresses are NATed too
	sed 's|^CFG_wireguard_address=.*|CFG_wireguard_address=192.168.89.24/32|; s|10\.7\.0\.|192.168.89.|g' "$D/cfg" > "$D/cfg32"
	cp "$D/cfg" "$D/cfg.keep"; cp "$D/cfg32" "$D/cfg"; : > "$D/rules"; rm -f "$D/state/fw"
	wg0 firewall
	check "firewall: a /32 tunnel address: the peers' addresses masqueraded (not disabled or keyless ones)" sh -c "
		r='$D/rules'; for s in 192.168.89.2/32 192.168.89.3/32 192.168.50.0/24; do
			grep -qx \"iptables nat POSTROUTING -s \$s -o ppp0 -j MASQUERADE\" \$r || exit 1
		done; ! grep -q -e '192.168.89.9/32' -e '192.168.89.10/32' -e '192.168.89.24/32' \$r"
	cp "$D/cfg.keep" "$D/cfg"; : > "$D/rules"; rm -f "$D/state/fw"; wg0 firewall
	sed -i '/^CFG_SECTIONS_ddns_host=/d' "$D/cfg"
	printf 'wan=ppp0\nwan_ip=100.70.12.34\nkind=cgnat\n' > "$D/bin/wan"
	echo '2: br0    inet6 2001:db8:1::1/64 scope global dynamic' > "$D/addr6"
	out=$(wg0 client p1)
	check "behind CGNAT, no DDNS name: the router's IPv6 address as endpoint" sh -c "echo '$out' | grep -qx 'Endpoint = \[2001:db8:1::1\]:51999'"
	printf 'wan=ppp0\nwan_ip=5.6.7.8\nkind=public\n' > "$D/bin/wan"
	out=$(wg0 client p1)
	check "public WAN, no DDNS name: the WAN address as endpoint" sh -c "echo '$out' | grep -qx 'Endpoint = 5.6.7.8:51999'"

	rm -f "$D/calls"
	wg0 down
	check "down: rules, routes and wg0 removed" sh -c "
		[ ! -s '$D/rules' ] && grep -qx 'ip link del dev wg0' '$D/calls' &&
		grep -q 'ip -4 route del 192.168.50.0/24 dev wg0' '$D/calls' && [ ! -d '$D/sys/class/net/wg0' ]"

	# a load that crashed the kernel: not tried again at the next start
	rm -rf "$D/sys/module"/* "$D/state/error"; : > "$D/calls"
	mkdir -p "$D/etc"; echo crashed > "$D/etc/wireguard.loading"
	check "an unfinished module load (crash) is not repeated: up refuses, says how to retry" sh -c "
		! PATH='$D/bin:$PATH' '$BB' sh '$D/wireguard' up 2>/dev/null && grep -q 'did not finish' '$D/state/error' &&
		! grep -q '^insmod' '$D/calls'"
	PATH="$D/bin:$PATH" "$BB" sh "$D/wireguard" retry 2>/dev/null
	check "retry: loads the modules again and clears the marker" sh -c "
		grep -q '^insmod.*wireguard.ko' '$D/calls' && [ ! -e '$D/etc/wireguard.loading' ]"

	rm -rf "$D/kmod/5.10.70"; rm -rf "$D/sys/module"/*
	check "no module for the running kernel: up fails with a clear error" sh -c "
		! PATH='$D/bin:$PATH' '$BB' sh '$D/wireguard' up 2>/dev/null && grep -q 'no WireGuard module for kernel 5.10.70' '$D/state/error'"

	pyjson "menu: Services > WireGuard after DDNS" "$TOP/package/luci-app-nijika/root/usr/share/luci/menu.d/luci-app-nijika.json" \
		"d['admin/services/wireguard']['action']['path'] == 'nijika/wireguard' and d['admin/services/wireguard']['order'] > d['admin/services/ddns']['order']"
	pyjson "ACL: wg_status to read, wg_keys and wg_client (private keys) to write" "$TOP/package/luci-app-nijika/root/usr/share/rpcd/acl.d/luci-app-nijika.json" \
		"'wg_status' in d['luci-app-nijika']['read']['ubus']['nijika'] and {'wg_keys', 'wg_client'} <= set(d['luci-app-nijika']['write']['ubus']['nijika']) and 'wg_client' not in d['luci-app-nijika']['read']['ubus']['nijika']"
}

# ------------------------------------------------------------------- kmod

# the modules built for the stock kernel (./build.sh kmod)
t_kmod() {
	echo "kmod (modules for the stock kernel: vermagic, symbols, load order)"
	local K="$TOP/build/kmod/5.10.70" S="$TOP/build/kmod/stock-kernel" X m
	X=$(ls -d "$TOP"/build/toolchain/*/bin 2>/dev/null | head -n 1)
	if [ ! -f "$K/modules.load" ] || [ ! -f "$S/vmlinux.symvers" ] || [ -z "$X" ]; then
		skp "kernel modules" "not built (./build.sh kmod)"
		return
	fi
	X="$X/aarch64-linux-"
	modinfo() { "${X}objcopy" -O binary --only-section=.modinfo "$1" /dev/stdout 2>/dev/null | tr '\0' '\n' | sed -n "s/^$2=//p"; }

	check "vermagic of every module = the stock kernel's (5.10.70 SMP mod_unload aarch64)" sh -c "
		for k in '$K'/*.ko; do
			[ \"\$('${X}objcopy' -O binary --only-section=.modinfo \"\$k\" /dev/stdout | tr '\0' '\n' | sed -n 's/^vermagic=//p')\" = '5.10.70 SMP mod_unload aarch64' ] || exit 1
		done"
	for k in "$K"/*.ko; do "${X}nm" "$k" | awk '$3 ~ /^__ksymtab_/ { sub(/^__ksymtab_/, "", $3); print $3 }'; done | sort -u > "$W/kmod.exp"
	for k in "$K"/*.ko; do "${X}nm" -u "$k" | awk '{ print $2 }'; done | sort -u > "$W/kmod.undef"
	cut -f 2 "$S/vmlinux.symvers" | sort -u > "$W/kmod.vmlinux"
	check "every symbol the modules need: exported by the stock kernel or by one of them" \
		sh -c "[ -z \"\$(comm -23 '$W/kmod.undef' \$(printf '%s\n' '$W/kmod.exp' '$W/kmod.vmlinux' | xargs sort -u | tee '$W/kmod.have' >/dev/null; echo '$W/kmod.have'))\" ]"
	check "modules.load: every module once, dependencies first" sh -c "
		[ \"\$(ls '$K' | sed -n 's/\.ko\$//p' | sort | tr '\n' ' ')\" = \"\$(sort '$K/modules.load' | tr '\n' ' ')\" ] || exit 1
		seen=' '
		while read -r m; do
			for d in \$('${X}objcopy' -O binary --only-section=.modinfo '$K'/\$m.ko /dev/stdout | tr '\0' '\n' | sed -n 's/^depends=//p' | tr ',' ' '); do
				case \"\$seen\" in *\" \$d \"*|*\" \$(echo \$d | tr _ -) \"*) ;; *) exit 1 ;; esac
			done
			seen=\"\$seen\$m \"
		done < '$K/modules.load'"
	check "WireGuard and the NEON ChaCha20/Poly1305 are among them, and CAKE" sh -c "
		grep -qx wireguard '$K/modules.load' && grep -qx chacha-neon '$K/modules.load' && grep -qx poly1305-neon '$K/modules.load' &&
		grep -qx sch_cake '$K/modules.load'"
	check "a load list per feature: wireguard.load every module but CAKE (modules.load order), sch_cake.load CAKE alone" sh -c "
		[ \"\$(cat '$K/wireguard.load')\" = \"\$(grep -vx sch_cake '$K/modules.load')\" ] &&
		[ \"\$(cat '$K/sch_cake.load')\" = sch_cake ] &&
		[ \"\$(ls '$K' | sed -n 's/\.load\$//p' | grep -v '^modules\$' | sort | tr '\n' ' ')\" = 'sch_cake wireguard ' ]"
	if [ -d "$TOP/build/stage/rtk/lib/modules" ]; then
		find "$TOP/build/stage/rtk/lib/modules" -name '*.ko' > "$W/kmod.stock"
		while read -r k; do "${X}nm" -u "$k"; done < "$W/kmod.stock" | awk '{ print $2 }' | sort -u > "$W/kmod.sundef"
		while read -r k; do "${X}nm" "$k" | awk '$3 ~ /^__ksymtab_/ { sub(/^__ksymtab_/, "", $3); print $3 }'; done < "$W/kmod.stock" | sort -u > "$W/kmod.sexp"
		check "ksymtab.py: the stock kernel's exports cover what all stock modules import" sh -c "
			[ -z \"\$(comm -23 '$W/kmod.sundef' \$(sort -u '$W/kmod.sexp' '$W/kmod.vmlinux' > '$W/kmod.shave'; echo '$W/kmod.shave'))\" ]"
	else
		skp "ksymtab.py against the stock modules" "no build/stage"
	fi
}

# --------------------------------------------------------------- lanmgmt

# lan-mgmt: LAN access to SSH/LuCI, the stock GUI's ports, ping from the WAN
t_lanmgmt() {
	echo "lanmgmt (router access rules in the stock iptables, ping from the WAN)"
	local D="$W/lanmgmt"
	mkdir -p "$D"
	# the stock iptables in the chroot: rules in a file, -C/-I/-D on it
	cat > "$D/run" <<RUN
#!/bin/sh
t=\${1##*/}; shift
op=\$1 chain=\$2; shift 2
[ "\$op" = -I ] && [ "\$1" = 1 ] && shift
line="\$t \$chain \$*"
case "\$op" in
	-C) grep -qxF -- "\$line" "$D/rules" 2>/dev/null ;;
	-I) echo "\$line" >> "$D/rules" ;;
	-D) grep -qxF -- "\$line" "$D/rules" || exit 1
	    awk -v l="\$line" '!d && \$0 == l { d = 1; next } { print }' "$D/rules" > "$D/rules.t"; mv "$D/rules.t" "$D/rules" ;;
esac
RUN
	chmod +x "$D/run"
	cat > "$D/functions.sh" <<FN
config_load() { . "$D/cfg"; }
config_get() { eval "\$1=\\\${CFG_\${2}_\${3}-\\\$4}"; }
config_get_bool() { local _v; config_get _v "\$2" "\$3" "\$4"; case "\$_v" in 1|on|true|yes|enabled) _v=1 ;; *) _v=0 ;; esac; eval "\$1=\\\$_v"; }
FN
	sed -e "s|^\. /lib/functions.sh|. $D/functions.sh|" -e "s|/usr/libexec/rtk/run|$D/run|g" \
		-e "s|/rtk/home/httpd/boa.conf|$D/boa.conf|" \
		"$TOP/package/rtk-vendor/files/usr/libexec/rtk/lan-mgmt" > "$D/lan-mgmt"
	echo 'Port 8080' > "$D/boa.conf"
	lm() { "$BB" sh "$D/lan-mgmt"; }

	: > "$D/cfg"; : > "$D/rules"
	lm
	check "defaults: SSH/LuCI from the LAN, stock GUI ports closed to all but the router itself" sh -c "
		r='$D/rules'; grep -qx 'iptables INPUT -i br0 -p tcp --dport 22 -j ACCEPT' \$r &&
		grep -qx 'ip6tables INPUT -i br0 -p tcp --dport 80 -j ACCEPT' \$r &&
		grep -qx 'iptables INPUT ! -i lo -p tcp --dport 8080 -j DROP' \$r && grep -qx 'iptables INPUT ! -i lo -p tcp --dport 443 -j DROP' \$r"
	check "default: ping from the WAN answered (IPv4 and IPv6, rate-limited), not the LAN rule" sh -c "
		r='$D/rules'; grep -qx 'iptables INPUT ! -i br0 -p icmp --icmp-type echo-request -m limit --limit 10/s --limit-burst 20 -j ACCEPT' \$r &&
		grep -qx 'ip6tables INPUT ! -i br0 -p icmpv6 --icmpv6-type echo-request -m limit --limit 10/s --limit-burst 20 -j ACCEPT' \$r &&
		! grep -q 'ip6tables INPUT .*-p icmp --icmp-type' \$r"
	n=$(wc -l < "$D/rules")
	lm
	check "run again (housekeep every minute): nothing added twice" sh -c "[ \$(wc -l < '$D/rules') -eq $n ]"
	echo "CFG_firewall_wan_ping=0" > "$D/cfg"
	lm
	check "wan_ping off: the ping rules removed, the rest kept" sh -c "
		! grep -q echo-request '$D/rules' && grep -q 'dport 22 -j ACCEPT' '$D/rules'"
}

# ------------------------------------------- LLDP / MNDP announcements

# package/nijika/src: the frames byte for byte (tests/announce_test.c), the
# daemon on the host, and when a user namespace is allowed, one round on a
# bridge of veth ports: both frames out of each wired port, none on wlan*.
t_announce() {
	echo "announce (LLDP and MNDP out of the LAN ports)"
	local src="$TOP/package/nijika/src" st="$TOP/build/stage"
	if command -v gcc >/dev/null; then
		gcc -std=c11 -Wall -Wextra -Werror -I"$src" -o "$W/announce_test" \
			"$TOP/tests/announce_test.c" "$src/announce.c" 2>"$W/gcc.err" &&
			check "frames: LLDP and MNDP byte for byte, checksums" sh -c "'$W/announce_test' | tail -n 1 | grep -q ' 0 failed'" ||
			bad "announce_test compiles" "$(cat "$W/gcc.err")"
		gcc -O2 -Wall -Wextra -Werror -I"$src" -o "$W/nbannounce" "$src/nbannounce.c" "$src/announce.c" 2>"$W/gcc.err" &&
			ok "nbannounce compiles (-Wall -Wextra -Werror)" || bad "nbannounce compiles" "$(cat "$W/gcc.err")"
	else
		skp "frames, nbannounce" "no gcc"
	fi
	if [ -x "$W/nbannounce" ] && [ -n "$PY" ] && command -v ip >/dev/null &&
	   unshare -rnm true 2>/dev/null; then
		cat > "$W/rx.py" <<'PYEOF'
import socket, sys, time
s = socket.socket(socket.AF_PACKET, socket.SOCK_RAW, socket.htons(3))
s.bind((sys.argv[1], 0)); s.settimeout(0.5)
seen = set(); end = time.time() + 2
while time.time() < end:
    try: b = s.recv(2000)
    except socket.timeout: continue
    if b[12:14] == b'\x88\xcc' and b'LAN1' in b and b'\x04\x07\x05eth0.2' in b: seen.add('lldp')
    if b[12:14] == b'\x08\x00' and b[23] == 17 and b[36:38] == b'\x16\x2e' and b'\xc0\xa8\x01\x01' in b[26:30]: seen.add('mndp')
print(' '.join(sorted(seen)) or 'none')
PYEOF
		unshare -rnm sh -c "
			mount -t sysfs sysfs /sys && ip link add br0 type bridge &&
			ip link add eth0.2 type veth peer name p2 && ip link add wlan0 type veth peer name pw &&
			ip link set eth0.2 master br0 && ip link set wlan0 master br0 &&
			for i in lo br0 eth0.2 wlan0 p2 pw; do ip link set \$i up; done &&
			ip addr add 192.168.1.1/24 dev br0 &&
			{ '$PY' -I '$W/rx.py' p2 > '$W/rx.p2' & '$PY' -I '$W/rx.py' pw > '$W/rx.pw' & sleep 0.5;
			  '$W/nbannounce' once -b br0 -p eth0.2=LAN1 -p wlan9 -V r0 > '$W/nb.once'
			  '$W/nbannounce' once -b br0 -l 0 > '$W/nb.auto'; wait; }" >/dev/null 2>&1
		check "a round on eth0.2: LLDP (port eth0.2, LAN1) and MNDP (from 192.168.1.1)" sh -c "
			[ \"\$(cat '$W/rx.p2')\" = 'lldp mndp' ] && grep -q '^2 frame(s) sent on eth0.2 (LAN1), wlan9' '$W/nb.once'"
		check "no -p: the bridge members except wlan*, nothing out of wlan0" sh -c "
			grep -q '^1 frame(s) sent on eth0.2\.' '$W/nb.auto' && [ \"\$(cat '$W/rx.pw')\" = none ]"
	else
		skp "a round on veth ports" "no gcc, python3, ip or user namespaces"
	fi
	check "device profile: the LAN ports reach /etc/nijika_release" sh -c "
		grep -q \"^DEVICE_LAN_PORTS='eth0.2=LAN1 \" '$TOP/devices/dpn-fx3060v-a1/device.conf' &&
		grep -q 'NIJIKA_LAN_PORTS=.\${DEVICE_LAN_PORTS' '$TOP/scripts/build-rootfs.sh'"
	check "service enabled, settings kept on upgrade (uci-defaults)" sh -c "
		grep -q '^for svc in .* nijika-announce[ ;]' '$TOP/scripts/assemble.sh' &&
		grep -q 'nijika.announce.lldp=' '$TOP/package/nijika-base/files/etc/uci-defaults/90-nijika-defaults' &&
		grep -q \"option lldp '1'\" '$TOP/package/nijika-base/files/etc/config/nijika'"
	if [ -f "$st/usr/libexec/nijika/nbannounce" ]; then
		check "stage: nbannounce static aarch64, executable" sh -c "
			[ -x '$st/usr/libexec/nijika/nbannounce' ] && [ -x '$st/usr/libexec/nijika/announce' ] &&
			readelf -h '$st/usr/libexec/nijika/nbannounce' | grep -q AArch64 &&
			! readelf -l '$st/usr/libexec/nijika/nbannounce' | grep -q INTERP &&
			[ -L '$st/etc/rc.d/S94nijika-announce' ]"
	else
		skp "staged nbannounce" "not built (./build.sh)"
	fi
}

# --------------------------------------------------------------- cpufreq

# /usr/libexec/nijika/cpufreq on a fake cpufreq sysfs: the userspace governor
# of the stock kernel (scaling_cur_freq follows scaling_setspeed), the speeds
# of the stock device tree, the trial marker of a speed above the boot speed.
t_cpufreq() {
	echo "cpufreq (CPU clock, nijika.cpu.freq)"
	local D="$W/cpufreq" P
	P="$D/sys/policy0"
	mkdir -p "$D/bin" "$P"
	cat > "$D/bin/uci" <<UCI
#!/bin/sh
[ "\$1" = -q ] && shift
case "\$1" in
	get) sed -n "s/^\$2=//p" "$D/uci" | grep . ;;
	set) k=\${2%%=*}; grep -v "^\$k=" "$D/uci" > "$D/uci.t"; echo "\$2" >> "$D/uci.t"; mv "$D/uci.t" "$D/uci" ;;
esac
exit 0
UCI
	chmod +x "$D/bin/uci"
	# busybox sh runs its own logger applet: the log goes to a file
	sed -e "s|^SYS=.*|SYS=$P|" -e "s|logger -t nijika-cpufreq|echo >> $D/log|" -e "s|^TEMP=.*|TEMP=$D/sys/temp|" -e "s|^STATE=.*|STATE=$D/run|" \
		-e "s|^TRIAL=.*|TRIAL=$D/trial|" -e "s|^TRIAL_SECS=.*|TRIAL_SECS=1|" \
		"$TOP/package/nijika/files/usr/libexec/nijika/cpufreq" > "$D/cpufreq"
	cf() { PATH="$D/bin:$PATH" "$BB" sh "$D/cpufreq" "$@"; }
	# power-on: the stock kernel's state at boot
	boot() {
		rm -rf "$D/run"
		echo 400000 > "$P/cpuinfo_min_freq"; echo 1200000 > "$P/cpuinfo_max_freq"
		echo 400000 > "$P/scaling_min_freq"; echo 1200000 > "$P/scaling_max_freq"
		echo '1200000 1100000 1000000 900000 800000 700000 625000 400000' > "$P/scaling_available_frequencies"
		echo userspace > "$P/scaling_available_governors"; echo userspace > "$P/scaling_governor"
		echo 1000000 > "$P/scaling_setspeed"; ln -sf scaling_setspeed "$P/scaling_cur_freq"
		echo 52400 > "$D/sys/temp"
	}
	setf() { echo "nijika.cpu.freq=$1" > "$D/uci"; }

	boot; setf default; : > "$D/log"
	cf apply boot
	check "default: the boot speed kept, nothing written to the overlay" sh -c "
		[ \$(cat '$P/scaling_setspeed') = 1000000 ] && [ \$(cat '$D/run/boot') = 1000000 ] && [ ! -e '$D/trial' ] &&
		grep -q 'CPU clock 1000 MHz' '$D/log'"
	setf 800
	cf apply
	check "800 MHz: set at once (below the boot speed: no trial)" sh -c "
		[ \$(cat '$P/scaling_setspeed') = 800000 ] && [ ! -e '$D/trial' ]"
	setf default
	cf apply
	check "back to default: the recorded boot speed" sh -c "[ \$(cat '$P/scaling_setspeed') = 1000000 ]"
	setf 1200
	cf apply
	check "1200 MHz: set, trial marker written" sh -c "
		[ \$(cat '$P/scaling_setspeed') = 1200000 ] && [ \$(cat '$D/trial') = 1200 ]"
	cf apply boot
	check "service restart during the trial: no revert" sh -c "
		[ \$(cat '$P/scaling_setspeed') = 1200000 ] && grep -qx 'nijika.cpu.freq=1200' '$D/uci'"
	sleep 2
	check "trial marker removed after TRIAL_SECS at the speed" sh -c "[ ! -e '$D/trial' ]"

	# hang at 1200 MHz before the trial ends, then power-on
	echo 1200 > "$D/trial"; boot; setf 1200; : > "$D/log"
	cf apply boot
	check "boot after a failed trial: boot speed, setting back to default" sh -c "
		[ \$(cat '$P/scaling_setspeed') = 1000000 ] && grep -qx 'nijika.cpu.freq=default' '$D/uci' &&
		[ ! -e '$D/trial' ] && grep -q 'did not run for' '$D/log'"
	boot; setf 1200
	cf apply boot
	check "boot after a good trial: 1200 MHz, a new trial" sh -c "
		[ \$(cat '$P/scaling_setspeed') = 1200000 ] && [ -e '$D/trial' ]"
	sleep 2

	boot; setf 1500; : > "$D/log"
	cf apply boot
	check "1500 MHz (not in the device tree): refused, boot speed" sh -c "
		[ \$(cat '$P/scaling_setspeed') = 1000000 ] && grep -q 'not a supported speed' '$D/log'"
	check "valid: 1100 and default yes, 1500 and 1.2 no" sh -c "
		PATH='$D/bin':\$PATH; '$BB' sh '$D/cpufreq' valid 1100 && '$BB' sh '$D/cpufreq' valid default &&
		! '$BB' sh '$D/cpufreq' valid 1500 && ! '$BB' sh '$D/cpufreq' valid 1.2"

	boot; echo performance > "$P/scaling_governor"; echo 'performance userspace' > "$P/scaling_available_governors"; setf 900
	cf apply boot
	check "another governor: switched to userspace" sh -c "
		[ \$(cat '$P/scaling_governor') = userspace ] && [ \$(cat '$P/scaling_setspeed') = 900000 ]"

	boot; setf 1100
	cf json > "$D/json"
	pyjson "json: status for LuCI (rpcd cpu_status)" "$D/json" \
		"d['supported'] and d['cur'] == 1000 and d['boot'] == 1000 and d['setting'] == '1100' and d['available'][0] == 1200 and len(d['available']) == 8 and d['temp'] == 52.4 and not d['trial']"
	pyjson "json: CPU usage counters of /proc/stat (busy, total)" "$D/json" \
		"len(d['stat']) == 2 and 0 <= d['stat'][0] <= d['stat'][1] and d['stat'][1] > 0"
	rm -rf "$P"
	check "no cpufreq in the kernel: apply does nothing" sh -c "
		PATH='$D/bin':\$PATH; '$BB' sh '$D/cpufreq' apply boot"
	PATH="$D/bin:$PATH" "$BB" sh "$D/cpufreq" json > "$D/json"
	pyjson "no cpufreq in the kernel: json says so, temperature and usage kept" "$D/json" \
		"d['supported'] is False and d['temp'] == 52.4 and len(d['stat']) == 2"

	check "service enabled, setting kept on upgrade, LuCI and ACL wired" sh -c "
		grep -q '^for svc in .* nijika-cpufreq[ ;]' '$TOP/scripts/assemble.sh' &&
		grep -q \"set nijika.cpu.freq='default'\" '$TOP/package/nijika-base/files/etc/uci-defaults/90-nijika-defaults' &&
		grep -q \"option freq 'default'\" '$TOP/package/nijika-base/files/etc/config/nijika' &&
		grep -q '\"cpu_status\"' '$TOP/package/luci-app-nijika/root/usr/share/rpcd/acl.d/luci-app-nijika.json' &&
		grep -q 'cpu_status) m_cpu_status' '$TOP/package/luci-app-nijika/root/usr/libexec/rpcd/nijika' &&
		grep -q 'callCpuStatus' '$TOP/package/luci-app-nijika/htdocs/luci-static/resources/view/nijika/settings.js' &&
		grep -q 'procd_add_reload_trigger nijika' '$TOP/package/rtk-vendor/files/etc/init.d/nijika-cpufreq'"
	# the speeds come from the stock device tree: the same list as the comment
	if [ -f "$TOP/build/stock/dtb" ] && [ -n "$PY" ]; then
		check "stock dtb: cpu@0 operating points 400-1200 MHz" "$PY" -I - "$TOP/build/stock/dtb" <<'EOF'
import struct, sys
d = open(sys.argv[1], 'rb').read()
off_s, off_str = struct.unpack('>II', d[8:16])
p, path = off_s, []
while True:
    tok, = struct.unpack('>I', d[p:p + 4]); p += 4
    if tok == 1:
        e = d.index(b'\0', p); path.append(d[p:e].decode()); p = (e + 4) & ~3
    elif tok == 2:
        path.pop()
    elif tok == 3:
        ln, no = struct.unpack('>II', d[p:p + 8]); p += 8; v = d[p:p + ln]; p = (p + ln + 3) & ~3
        n = d[off_str + no:d.index(b'\0', off_str + no)].decode()
        if path[-1:] == ['cpu@0'] and n == 'operating-points':
            khz = [struct.unpack('>I', v[i:i + 4])[0] for i in range(0, len(v), 8)]
            assert sorted(k // 1000 for k in khz) == [400, 625, 700, 800, 900, 1000, 1100, 1200], khz
            sys.exit(0)
    elif tok == 9:
        sys.exit('no operating-points in cpu@0')
EOF
	else
		skp "stock dtb operating points" "no build/stock/dtb"
	fi
}

# ------------------------------------------------------------------- main

groups="${*:-syntax json lint origin banks parsers oltcache wrapper ucimirror spi lanmgmt apply qos dhcpstatic easymesh bridge halfbridge redial wifi ddns wireguard announce cpufreq kmod helpers stockshell bootenv fwu banner theme}"
for g in $groups; do
	case "$g" in
		syntax|json|lint|origin|banks|parsers|oltcache|wrapper|ucimirror|spi|lanmgmt|apply|qos|dhcpstatic|easymesh|bridge|halfbridge|redial|wifi|ddns|wireguard|announce|cpufreq|kmod|helpers|stockshell|bootenv|fwu|banner|theme) "t_$g" ;;
		*) echo "unknown group: $g"; exit 2 ;;
	esac
done
echo
echo "passed $pass, failed $fail, skipped $skip"
[ "$fail" -eq 0 ]
