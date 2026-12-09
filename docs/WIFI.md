# WiFi on the DPN-FX3060V A1

The radios are run by the stock Realtek stack inside `/rtk`: the `rtk_wifi6`
driver (RTL8852CE for 5 GHz, RTL8192XBE for 2.4 GHz, AX3000 class),
hostapd 2.10, and libmib, which writes `/var/hostapd.conf.<radio>` from the
stock configuration and (re)starts hostapd (`config_WLAN`). NijikaWrt sets
the stock configuration (Network > Wireless, `/etc/config/rtk`) and, where
the stock firmware leaves a feature out, adds it around the stock programs.

Findings below were checked on the stock V1.1.2 binaries (libmib, hostapd,
`rtk_wifi6.ko`) and on the test unit; the Realtek SDK sources in
`~/Public/rsdk` are older than the stock firmware in places (802.11r).

## Feature support

| Feature | Status | How |
|---|---|---|
| 802.11ax (WiFi 6) | yes | band bits 128 (`WLAN_BAND`, `WLAN1_BAND`, records' `wlanBand`) |
| 802.11ax only / no legacy | yes | band 128 (ax only), 136/138 on 2.4 GHz, 192/200 on 5 GHz; libmib writes `/proc/net/rtk_wifi6/<if>/deny_legacy` |
| OFDMA | yes | `WLAN_OFDMA_ENABLED` / `WLAN1_OFDMA_ENABLED` (driver mib `ofdma_enable`); NijikaWrt default on |
| TX beamforming | yes (stock on) | driver mib `txbf` = 1; MU (`txbf_mu`) 0 |
| WPA3 (SAE), WPA2+WPA3, PMF | yes | per SSID `encrypt` 16 / 20, `dotIEEE80211W`, `sae_pwe` |
| 802.11r fast roaming | yes, WPA2 and WPA3 | per SSID `WLAN_FT_ENABLE`; libmib `apply_11r` (0x1fc3dc) covers encrypt 4, 6, 16, 20 and adds FT-PSK / FT-SAE (`hapd_get_wpa_key_mgmt`, 0x1fcbe8); seen in the live `wpa_key_mgmt` |
| 802.11k / 802.11v | yes | per SSID `rm_activated`, `BssTransEnable` |
| Band steering | only with the same SSID | `WIFI_STA_CONTROL` (bit 0 on, bit 1 prefer 2.4 GHz), `wlan_manager`; only when both main SSIDs have the same name and security (`rtk_wlan_get_band_steering_status`), libmib switches it off otherwise; the Wireless page switches it on when they match |
| EasyMesh | yes | `MAP_CONTROLLER`; NijikaWrt pins the controller role (`nijika.vendor.easymesh`, see BOA.md); agent role for a satellite, WiFi or wired (LAN port) backhaul; setup in [MESH.md](MESH.md), other vendors in [MESH-INTEROP.md](MESH-INTEROP.md) |
| WPS | yes | `hostapd_cli wps_pbc` / `wps_pin`, enable via the root SSID's `wsc_disabled` |
| BSS colouring | added by NijikaWrt | not in the stock configuration (see below) |
| TWT | **no** | not supported by the driver (see below) |
| Superchannel | added by NijikaWrt (developer option) | the driver's channel plan with the most channels: 5 GHz 169, 173, 177, 2.4 GHz 14 (see below) |
| Country and power limits | country set by NijikaWrt (Wireless Experimental) | the country code of each radio (NijikaWrt > Settings, default 2.4 GHz AU, 5 GHz US), the countries of the driver, their channels and the transmit power limits per regulation: [WIFI-COUNTRY.md](WIFI-COUNTRY.md) |

## BSS colouring

libmib never writes `he_bss_color`, so hostapd 2.10 leaves BSS colouring
disabled (its default). hostapd takes the setting (`set he_bss_color N` on
the control socket was accepted, the APs restarted with it), and the driver
has the code to program it (`HE_operation_handler`,
`rtw_hal_bb_set_bss_color`, `halbb_set_bss_color_8852c` / `_8192xb`).

NijikaWrt therefore adds it: the stock `/bin/hostapd` is a wrapper
(`rtk/bin/hostapd`, real binary in `/lib/nijika/hostapd`) that appends
`he_bss_color=<1..63>` to the config libmib wrote, one colour per radio
from the last byte of its BSSID, when `nijika.wifi.bss_color_<radio>` is on
(default; Network > Wireless > Advanced). Turning it off or on restarts WiFi.

Not verified on air yet: the driver does not log the colour it uses. A scan
from a Linux client shows it (no monitor mode needed):

```
sudo iw dev <wifi interface> scan | grep -E "SSID: |BSS Color"
```

## Superchannel (developer option)

A setting in the manner of the MikroTik "superchannel" country: the radio
uses the channels the driver knows beyond the standard plan. Not tested on
the test unit yet.

The channel list comes from the `rtk_wifi6` driver's channel plan (the
wiphy is self-managed, `REGULATORY_WIPHY_SELF_MANAGED`). libmib gives
hostapd the flash country (`country_code=`), and hostapd sets it in the
driver when it starts (B1 test unit: MY, read back as `ETSI    ax ac`); a
plan written before hostapd starts may be replaced by it (not tested with
Superchannel). The plan is shown in `/proc/net/rtk_wifi6/<if>/chan_plan`
(the first line reads `chplan:0x76` or, for a country, the regulation, as
`ETSI    ax ac`). Writing a plan id
to that file sets the plan of the chip (both radios are separate chips) and
updates the wiphy channel flags hostapd reads. The plans with the most
channels in the driver's map (Realtek LUNA SDK, `rtw_chplan.c`):

| Radio | Plan | Channels | Regulatory domain (power limit table) |
|---|---|---|---|
| 5 GHz (`wlan0`) | `0x1B` | 36-177 (169, 173, 177 added), DFS on 52-144 | FCC |
| 2.4 GHz (`wlan1`) | `0x23` | 1-14, all active | MKK |

How NijikaWrt sets it:

* `nijika.wifi.superchannel_<radio>` (default 0). Network > Wireless >
  Radio shows the switch and the added channels only with Nijika > Settings
  > Developer options on; with the developer options off, a radio that has
  it on keeps it and the page shows it read-only.
* `stock-services` writes the switch `/rtk/var/nijika/superchannel.<radio>`;
  a change restarts WiFi.
* The hostapd wrapper (`rtk/bin/hostapd`), before hostapd starts: with the
  switch and a fixed channel (`channel=` above 0 in the config libmib
  wrote) it keeps the current plan id in `/var/nijika/chplan.<radio>` and
  writes `0x1B` (channel above 14) or `0x23`. With the switch off or Auto
  channel it writes the kept plan id back. A plan the driver does not print
  as a hex id is not kept; a reboot sets the driver default again.
* DFS stays on: radar detection and the channel availability check on
  52-144 are unchanged. The transmit power stays at the calibrated level and
  under the power limit table of the plan's regulatory domain.

Clients connect only on channels their own regulatory domain allows: most
phones and laptops do not use 2.4 GHz channel 14 or 5 GHz 169-177. The radio
regulations of the country of use apply to the operator of the device.

## TWT (Target Wake Time): not available

Tried on the test unit (r27, 2026-10-16), at runtime only:

1. The driver has a mib `twt_enable`, 0 on both radios; libmib never sets it.
   `iwpriv wlan0|wlan1 set_mib twt_enable=1` is accepted (`get_mib` reads 1,
   and it survives a WiFi restart).
2. The AP's HE MAC capabilities (`/proc/net/rtk_wifi6/<if>/ap_info`,
   `he_cap` byte 0) stay `0x23`: TWT requester set, **TWT responder not
   set**, before and after, also after the WiFi restart.
3. hostapd accepted `set he_twt_responder 1`, but hostapd can only clear the
   responder bit, not add one the driver does not report.
4. The driver says why: its PHL layer has a TWT capability flag `twt_sup`
   that is false on this hardware/firmware, and every TWT entry point bails
   out ("rtw_phl_twt_...(): twt_sup == false", "AP does not support TWT
   responder").

So an access point on this unit cannot offer TWT, whatever the mib says;
that is fixed in the stock driver (and its firmware). The `twt_enable` mib
is not set by NijikaWrt (it changes nothing; a reboot clears the test
value). TWT matters mostly for battery-powered WiFi 6 clients (IoT,
phones in standby); they fall back to normal power save.
