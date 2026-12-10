# WiFi Country and Transmit Power Limits

This page shows the wireless countries of the stock firmware V1.1.2 (A1) and
V2.0.6 (B1), the channels of each country, and the transmit power limits of
the 2.4 GHz and 5 GHz radios per regulation.

## Sources

* Stock firmware: A1 `DPN-FX3060V_V1.1.2 -- Wed Nov 8 10:50:56 CST 2023`,
  B1 `DPN-FX3060V_V2.0.6 -- Thu Nov 21 14:36:45 CST 2024`.
* Country table: the `rtk_wifi6.ko` driver of each firmware (tables
  `cdmap`, `rdmap`, `chdef2g`, `chdef5g`; structure layout from the Realtek
  LUNA SDK, `phl_country.h` and `phl_chnlplan.h`). Both firmware versions
  have the same 238 countries with the same domain codes, regulations and
  channel sets.
* Power limits: `/etc/conf/<chip>/RFE<n>/<FEM>/TXPWR_LMT.txt` of the stock
  rootfs. The files are byte-identical in V1.1.2 and V2.0.6. The driver
  loads the file of the RFE directory first, then the file of the front-end
  module (FEM) subdirectory, which replaces it. The UART logs show the files
  each board loads (`_hal_dl_ext_para_file`):

| Hardware | Radio | Power limit file (last loaded) |
|---|---|---|
| A1 | 2.4 GHz (`wlan1`, RTL8192XB) | `rtl8192xbe/RFE50/PON_2G/TXPWR_LMT.txt` |
| A1 | 5 GHz (`wlan0`, RTL8852CE) | `rtl8852ce/RFE51/SKY85791/TXPWR_LMT.txt` |
| B1 | 2.4 GHz (`wlan1`, RTL8192XB) | `rtl8192xbe/RFE54/RTK66287/TXPWR_LMT.txt` |
| B1 | 5 GHz (`wlan0`, RTL8852CE) | `rtl8852ce/RFE54/RTK66587_BPF/TXPWR_LMT.txt` |

  The A1 and B1 files differ only in the first comment line: the power limit
  values are the same, and the tables below apply to both.

## Country selection on the stock firmware

* The stock web GUI has no country setting. `wlbasic.asp` has a regulatory
  domain field (`regdomain_demo`) that is shown only with
  `WIFI_REGDOMAIN_DEMO` set; it is 0 on the stock configuration.
* The flash keeps `HW_WLAN0_COUNTRYSTR` / `HW_WLAN1_COUNTRYSTR` (`MY` on the
  A1 test unit), `HW_WLAN0_REG_DOMAIN` / `HW_WLAN1_REG_DOMAIN` (3) and
  `HW_COUNTRY_CODE` (65535).
* libmib writes `HW_WLAN0_COUNTRYSTR` to `country_code=` (with
  `ieee80211d=1`) of the hostapd config of both radios; `HW_WLAN1_COUNTRYSTR`
  is not used for it (measured on the B1 test unit, NijikaWrt r78:
  `HW_WLAN1_COUNTRYSTR` US with `HW_WLAN0_COUNTRYSTR` MY gives
  `country_code=MY` in `hostapd.conf.wlan1`). hostapd sets the country in
  the driver when it starts: on the B1 test unit both radios read
  `ETSI    ax ac` (MY) after boot. hostapd sets the country for every radio
  of the system: with a different country in each config, the hostapd
  started last sets the country of both radios.
* `HW_WLAN0_REG_DOMAIN` / `HW_WLAN1_REG_DOMAIN` hold the stock regulation
  domain (`wlbasic.asp` list: 1 FCC, 2 IC, 3 ETSI, 4 SPAIN, 5 FRANCE, 6 MKK,
  7 ISRAEL, 8 MKK1, 9 MKK2, 10 MKK3, 11 NCC, 12 RUSSIAN, 13 CN, 14 GLOBAL,
  15 WORLD-WIDE). libmib gives it to the driver as the `regdomain` mib; the
  rtk_wifi6 driver keeps the value and does not use it (Realtek LUNA SDK).
* The power regulation does not follow it. Both UART logs (A1 V1.1.2, B1
  V2.0.6) show `Set regular_idx:2 (REGULATION_FCC)` for each radio. The
  stock firmware therefore runs with the channels of the flash country and
  the FCC power regulation.

How the driver selects the power limit table when a country is set (read in
the Realtek LUNA SDK, not tested on the test unit):

1. The country gives a domain code; the domain code gives a regulation and
   a channel set for each band (country list below).
2. Five countries have a power limit override: CL (CHILE), GB (UK),
   QA (QATAR), UA (UKRAINE), CN (CN). The `@@CountryCode` lines at the top of
   the power limit files name the same countries.
3. A regulation without a column in the loaded file uses `WW`: per channel,
   the lowest value of all columns of the file. The 2.4 GHz files have no
   NCC column; the 5 GHz files have no NCC, CHILE, MEXICO, QATAR or UKRAINE
   column.
4. `NA` in a power limit file means no limit from the table (the driver sets
   its maximum value); the power-by-rate calibration still applies. The
   channel set of the country decides whether the channel is used.

## Country code on NijikaWrt (Wireless Experimental)

The driver takes a country at `/proc/net/rtk_wifi6/<if>/country_code` (two
letters, for example `echo MY > /proc/net/rtk_wifi6/wlan0/country_code`);
reading the file shows the regulation of the country and its protocols
(` ACMA    ax ac`). Measured on the B1 test unit (NijikaWrt r72):

* The country selects the channel list of the radio
  (`/proc/net/rtk_wifi6/<if>/chan_plan`).
* The transmit power does not change. `rf pwr_table limit 0` and
  `rf pwr_table rate 0` written to `/proc/net/rtk_wifi6/<if>/odm/phl_cmd`
  (then read from the same file) show the regulation and the power in use:
  with AU, US and MY the regulation stays FCC on both radios, the power limit
  is `Disable Limit` (switched off by the efuse), and the power by rate is
  the same (2.4 GHz, per path: CCK 25 dBm, MCS0-3 24 dBm, MCS10-11 18 dBm).
  On this unit the power limit tables below do not apply.
* A write produces no log message, hostapd stays enabled on its channel and
  the beacons continue. At every WiFi start hostapd sets the country of its
  config again (see above), which replaces a country written before.

NijikaWrt > Settings > Wireless Experimental sets one country for both
radios (`nijika.wifi.country`, default US) in the stock configuration
(`/usr/libexec/rtk/wifi-country`):

* The country goes to `HW_WLAN0_COUNTRYSTR` and `HW_WLAN1_COUNTRYSTR`, its
  regulation domain to `HW_WLAN0_REG_DOMAIN` and `HW_WLAN1_REG_DOMAIN`. The
  domain comes from `/usr/share/nijika/wifi-countries.tsv` (code, power limit
  column of the country list below, domain): FCC 1, IC 2, ETSI 3, MKK 6,
  CN 13, WW 15; the columns without a stock domain take the one of the
  driver's fallback table (`_txpwr_lmt_alternate`, `rtw_chplan.c`): ACMA,
  KCC, UK, QATAR and UKRAINE 3 (ETSI), CHILE and MEXICO 1 (FCC). MY gives 3,
  as the stock configuration.
* At every boot the values are written before the stock WiFi starts
  (`wifi-country boot` in `vendor-boot`, after configd is up): a firmware
  update or a reset of the stock configuration (MY, 3) changes them to the
  NijikaWrt country at the next boot, without a WiFi restart.
* A change (Save & Apply) writes them and restarts WiFi (`rtk-apply wlan`);
  a reboot is not needed. Measured on the B1 test unit (NijikaWrt r78,
  UART): `flash set HW_WLAN0_COUNTRYSTR US` changes `flash get` at once and
  leaves the driver and the hostapd configs as they are; after `rtk-apply
  wlan` both hostapd configs have `country_code=US` and both radios read
  `FCC     ax ac`.
* The hostapd wrapper leaves `country_code=` as libmib wrote it and writes
  no country to the driver. The stock firmware bank reads the same flash
  values.
* r75 to r78 had a country per radio (`country_wlan0`, `country_wlan1`,
  default 2.4 GHz AU), written to `country_code=` of each hostapd config and
  to `/proc/net/rtk_wifi6/<if>/country_code` while hostapd was up. The
  upgrade replaces them with `nijika.wifi.country` US.

## Country list

Columns:

* Domain: the domain code of the country (channel plan id, as
  `/proc/net/rtk_wifi6/<if>/chan_plan` shows it).
* 2.4 GHz, 5 GHz: the channel set (tables below); `-`: no 5 GHz channels.
* 2.4 GHz limit, 5 GHz limit: the column of the power limit file the
  country uses (rules above).
* Modes: the protocols the country entry accepts (`b/g/n`, `a`, `ac`,
  `ax`).

### 2.4 GHz channel sets

| Set | Channels | Passive scan |
|---|---|---|
| G1 | 1-13 | 12-13 |
| G2 | 1-13 | none |
| G3 | 1-11 | none |
| G4 | 1-14 | none |

### 5 GHz channel sets

| Set | Channels | DFS | Passive scan |
|---|---|---|---|
| A1 | 36-64, 100-116, 132-140, 149-165 | 52-64, 100-116, 132-140 | none |
| A2 | 36-64, 100-140 | 52-64, 100-140 | none |
| A3 | 36-64, 100-140, 149-165 | 52-64, 100-140 | none |
| A4 | 36-48, 149-165 | none | none |
| A5 | 36-64, 149-165 | 52-64 | none |
| A6 | 36-64, 149-161 | 52-64 | none |
| A7 | 149-165 | none | none |
| A8 | 36-64 | 52-64 | none |
| A9 | 36-48 | none | none |
| A10 | 36-64, 132-140, 149-165 | 52-64, 132-140 | none |
| A11 | 36-64, 100-116, 132-140 | 52-64, 100-116, 132-140 | none |
| A12 | 36-64, 132-140 | 52-64, 132-140 | none |
| A13 | 36-64, 100-144, 149-165 | 52-64, 100-144 | none |
| A14 | 36-64, 100-128, 149-165 | 52-64, 100-128 | none |
| A15 | 52-64, 149-165 | 52-64 | none |
| A16 | 36-64, 100-116, 132-144, 149-165 | 52-64, 100-116, 132-144 | none |
| A17 | 36-64, 100-144 | 52-64, 100-144 | none |
| A18 | 36-64, 100-132 | 52-64, 100-132 | none |
| A19 | 36-64, 100-116 | 52-64, 100-116 | none |

### Countries

| Code | Country | Domain | 2.4 GHz | 5 GHz | 2.4 GHz limit | 5 GHz limit | Modes |
|---|---|---|---|---|---|---|---|
| AD | Andorra | 0x3A | G2 | A2 | ETSI | ETSI | b/g/n/a/ac/ax |
| AE | United Arab Emirates | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| AF | Afghanistan | 0x42 | G2 | A9 | ETSI | ETSI | b/g/n/a/ac/ax |
| AG | Antigua and Barbuda | 0x76 | G2 | A13 | FCC | FCC | b/g/n/a/ac/ax |
| AI | Anguilla | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| AL | Albania | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| AM | Armenia | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| AN | Netherlands Antilles | 0x76 | G2 | A13 | FCC | FCC | b/g/n/a/ac/ax |
| AO | Angola | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| AQ | Antarctica | 0x26 | G1 | A2 | ETSI | ETSI | b/g/n/a/ac/ax |
| AR | Argentina | 0x4D | G2 | A1 | MEXICO | WW | b/g/n/a/ac/ax |
| AS | American Samoa | 0x76 | G2 | A13 | FCC | FCC | b/g/n/a/ac/ax |
| AT | Austria | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| AU | Australia | 0x03 | G2 | A16 | ACMA | ACMA | b/g/n/a/ac/ax |
| AW | Aruba | 0x76 | G2 | A13 | FCC | FCC | b/g/n/a/ac/ax |
| AZ | Azerbaijan | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| BA | Bosnia and Herzegovina | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| BB | Barbados | 0x76 | G2 | A13 | FCC | FCC | b/g/n/a/ac/ax |
| BD | Bangladesh | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| BE | Belgium | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| BF | Burkina Faso | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| BG | Bulgaria | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| BH | Bahrain | 0x06 | G2 | A5 | ETSI | ETSI | b/g/n/a/ac/ax |
| BI | Burundi | 0x3A | G2 | A2 | ETSI | ETSI | b/g/n/a/ac/ax |
| BJ | Benin | 0x3A | G2 | A2 | ETSI | ETSI | b/g/n/a/ac/ax |
| BM | Bermuda | 0x76 | G2 | A13 | FCC | FCC | b/g/n/a/ac/ax |
| BN | Brunei Darussalam | 0x06 | G2 | A5 | ETSI | ETSI | b/g/n/a/ac/ax |
| BO | Bolivia | 0x61 | G2 | A1 | FCC | FCC | b/g/n/a/ac/ax |
| BR | Brazil | 0x62 | G2 | A3 | FCC | FCC | b/g/n/a/ac/ax |
| BS | Bahamas | 0x76 | G2 | A13 | FCC | FCC | b/g/n/a/ac/ax |
| BT | Bhutan | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| BV | Bouvet Island | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| BW | Botswana | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| BY | Belarus | 0x08 | G2 | A12 | ETSI | ETSI | b/g/n/a/ac |
| BZ | Belize | 0x76 | G2 | A13 | FCC | FCC | b/g/n/a/ac/ax |
| CA | Canada | 0x2B | G2 | A16 | IC | IC | b/g/n/a/ac/ax |
| CC | Cocos (Keeling) Islands | 0x3A | G2 | A2 | ETSI | ETSI | b/g/n/a/ac/ax |
| CD | Congo, The Democratic Republic of the | 0x3A | G2 | A2 | ETSI | ETSI | b/g/n/a/ac/ax |
| CF | Central African Republic | 0x3A | G2 | A2 | ETSI | ETSI | b/g/n/a/ac/ax |
| CG | Congo | 0x3A | G2 | A2 | ETSI | ETSI | b/g/n/a/ac/ax |
| CH | Switzerland | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| CI | Côte d'Ivoire | 0x42 | G2 | A9 | ETSI | ETSI | b/g/n/a/ac/ax |
| CK | Cook Islands | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| CL | Chile | 0x76 | G2 | A13 | CHILE | WW | b/g/n/a/ac/ax |
| CM | Cameroon | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| CN | China | 0x06 | G2 | A5 | CN | CN | b/g/n/a/ac/ax |
| CO | Colombia | 0x76 | G2 | A13 | FCC | FCC | b/g/n/a/ac/ax |
| CR | Costa Rica | 0x76 | G2 | A13 | FCC | FCC | b/g/n/a/ac/ax |
| CV | Cabo Verde | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| CX | Christmas Island | 0x03 | G2 | A16 | ACMA | ACMA | b/g/n/a/ac/ax |
| CY | Cyprus | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| CZ | Czechia | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| DE | Germany | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| DJ | Djibouti | 0x3A | G2 | A2 | ETSI | ETSI | b/g/n/a/ac/ax |
| DK | Denmark | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| DM | Dominica | 0x76 | G2 | A13 | FCC | FCC | b/g/n/a/ac/ax |
| DO | Dominican Republic | 0x76 | G2 | A13 | FCC | FCC | b/g/n/a/ac/ax |
| DZ | Algeria | 0x00 | G2 | A18 | ETSI | ETSI | b/g/n/a/ac/ax |
| EC | Ecuador | 0x76 | G2 | A13 | FCC | FCC | b/g/n/a/ac/ax |
| EE | Estonia | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| EG | Egypt | 0x3C | G2 | A8 | ETSI | ETSI | b/g/n/a/ac/ax |
| EH | Western Sahara | 0x3C | G2 | A8 | ETSI | ETSI | b/g/n/a/ac/ax |
| ER | Eritrea | 0x3A | G2 | A2 | ETSI | ETSI | b/g/n/a/ac/ax |
| ES | Spain | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| ET | Ethiopia | 0x3A | G2 | A2 | ETSI | ETSI | b/g/n/a/ac/ax |
| FI | Finland | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| FJ | Fiji | 0x76 | G2 | A13 | FCC | FCC | b/g/n/a/ac/ax |
| FK | Falkland Islands (Malvinas) | 0x3A | G2 | A2 | ETSI | ETSI | b/g/n/a/ac/ax |
| FM | Micronesia, Federated States of | 0x76 | G2 | A13 | FCC | FCC | b/g/n/a/ac/ax |
| FO | Faroe Islands | 0x3A | G2 | A2 | ETSI | ETSI | b/g/n/a/ac/ax |
| FR | France | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| GA | Gabon | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| GB | United Kingdom | 0x0B | G2 | A13 | UK | UK | b/g/n/a/ac/ax |
| GD | Grenada | 0x76 | G2 | A13 | FCC | FCC | b/g/n/a/ac/ax |
| GE | Georgia | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| GF | French Guiana | 0x3A | G2 | A2 | ETSI | ETSI | b/g/n/a/ac/ax |
| GG | Guernsey | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| GH | Ghana | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| GI | Gibraltar | 0x3A | G2 | A2 | ETSI | ETSI | b/g/n/a/ac/ax |
| GL | Greenland | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| GM | Gambia | 0x3A | G2 | A2 | ETSI | ETSI | b/g/n/a/ac/ax |
| GN | Guinea | 0x3A | G2 | A2 | ETSI | ETSI | b/g/n/a/ac/ax |
| GP | Guadeloupe | 0x3A | G2 | A2 | ETSI | ETSI | b/g/n/a/ac/ax |
| GQ | Equatorial Guinea | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| GR | Greece | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| GS | South Georgia and the South Sandwich Islands | 0x3A | G2 | A2 | ETSI | ETSI | b/g/n/a/ac/ax |
| GT | Guatemala | 0x76 | G2 | A13 | FCC | FCC | b/g/n/a/ac/ax |
| GU | Guam | 0x76 | G2 | A13 | FCC | FCC | b/g/n/a/ac/ax |
| GW | Guinea-Bissau | 0x3A | G2 | A2 | ETSI | ETSI | b/g/n/a/ac/ax |
| GY | Guyana | 0x44 | G3 | A7 | WW | WW | b/g/n/a/ac/ax |
| HK | Hong Kong | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| HM | Heard Island and McDonald Islands | 0x03 | G2 | A16 | ACMA | ACMA | b/g/n/a/ac/ax |
| HN | Honduras | 0x76 | G2 | A13 | FCC | FCC | b/g/n/a/ac/ax |
| HR | Croatia | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| HT | Haiti | 0x76 | G2 | A13 | FCC | FCC | b/g/n/a/ac |
| HU | Hungary | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| ID | Indonesia | 0x5D | G2 | A6 | ETSI | ETSI | b/g/n/a/ac/ax |
| IE | Ireland | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| IL | Israel | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| IM | Isle of Man | 0x3A | G2 | A2 | ETSI | ETSI | b/g/n/a/ac/ax |
| IN | India | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| IO | British Indian Ocean Territory | 0x3A | G2 | A2 | ETSI | ETSI | b/g/n/a/ac/ax |
| IQ | Iraq | 0x05 | G2 | A4 | ETSI | ETSI | b/g/n/a/ac/ax |
| IR | Iran | 0x3A | G2 | A2 | ETSI | ETSI | b/g/n |
| IS | Iceland | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| IT | Italy | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| JE | Jersey | 0x3A | G2 | A2 | ETSI | ETSI | b/g/n/a/ac/ax |
| JM | Jamaica | 0x76 | G2 | A13 | FCC | FCC | b/g/n/a/ac/ax |
| JO | Jordan | 0x05 | G2 | A4 | ETSI | ETSI | b/g/n/a/ac/ax |
| JP | Japan | 0x7D | G4 | A17 | MKK | MKK | b/g/n/a/ac/ax |
| KE | Kenya | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| KG | Kyrgyzstan | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| KH | Cambodia | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| KI | Kiribati | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| KM | Comoros | 0x3A | G2 | A2 | ETSI | ETSI | b/g/n/a/ac/ax |
| KN | Saint Kitts and Nevis | 0x76 | G2 | A13 | FCC | FCC | b/g/n/a/ac/ax |
| KR | South Korea | 0x4B | G2 | A13 | KCC | KCC | b/g/n/a/ac/ax |
| KW | Kuwait | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| KY | Cayman Islands | 0x76 | G2 | A13 | FCC | FCC | b/g/n/a/ac/ax |
| KZ | Kazakhstan | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| LA | Laos | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| LB | Lebanon | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| LC | Saint Lucia | 0x76 | G2 | A13 | FCC | FCC | b/g/n/a/ac/ax |
| LI | Liechtenstein | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| LK | Sri Lanka | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| LR | Liberia | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| LS | Lesotho | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| LT | Lithuania | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| LU | Luxembourg | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| LV | Latvia | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| LY | Libya | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| MA | Morocco | 0x3C | G2 | A8 | ETSI | ETSI | b/g/n/a/ac/ax |
| MC | Monaco | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| MD | Moldova | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| ME | Montenegro | 0x3A | G2 | A2 | ETSI | ETSI | b/g/n/a/ac/ax |
| MF | Saint Martin (French part) | 0x76 | G2 | A13 | FCC | FCC | b/g/n/a/ac/ax |
| MG | Madagascar | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| MH | Marshall Islands | 0x76 | G2 | A13 | FCC | FCC | b/g/n/a/ac/ax |
| MK | North Macedonia | 0x3A | G2 | A2 | ETSI | ETSI | b/g/n/a/ac/ax |
| ML | Mali | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| MM | Myanmar | 0x3A | G2 | A2 | ETSI | ETSI | b/g/n/a/ac/ax |
| MN | Mongolia | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| MO | Macao | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| MP | Northern Mariana Islands | 0x76 | G2 | A13 | FCC | FCC | b/g/n/a/ac/ax |
| MQ | Martinique | 0x3A | G2 | A2 | ETSI | ETSI | b/g/n/a/ac/ax |
| MR | Mauritania | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| MS | Montserrat | 0x3A | G2 | A2 | ETSI | ETSI | b/g/n/a/ac/ax |
| MT | Malta | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| MU | Mauritius | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| MV | Maldives | 0x3C | G2 | A8 | ETSI | ETSI | b/g/n/a/ac/ax |
| MW | Malawi | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| MX | Mexico | 0x4D | G2 | A1 | MEXICO | WW | b/g/n/a/ac/ax |
| MY | Malaysia | 0x07 | G2 | A14 | ETSI | ETSI | b/g/n/a/ac/ax |
| MZ | Mozambique | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| NA | Namibia | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| NC | New Caledonia | 0x3A | G2 | A2 | ETSI | ETSI | b/g/n/a/ac/ax |
| NE | Niger | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| NF | Norfolk Island | 0x03 | G2 | A16 | ACMA | ACMA | b/g/n/a/ac/ax |
| NG | Nigeria | 0x75 | G1 | A15 | ETSI | ETSI | b/g/n/a/ac/ax |
| NI | Nicaragua | 0x76 | G2 | A13 | FCC | FCC | b/g/n/a/ac/ax |
| NL | Netherlands | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| NO | Norway | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| NP | Nepal | 0x06 | G2 | A5 | ETSI | ETSI | b/g/n/a/ac/ax |
| NR | Nauru | 0x3A | G2 | A2 | ETSI | ETSI | b/g/n/a/ac/ax |
| NU | Niue | 0x03 | G2 | A16 | ACMA | ACMA | b/g/n/a/ac/ax |
| NZ | New Zealand | 0x03 | G2 | A16 | ACMA | ACMA | b/g/n/a/ac/ax |
| OM | Oman | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| PA | Panama | 0x76 | G2 | A13 | FCC | FCC | b/g/n/a/ac/ax |
| PE | Peru | 0x76 | G2 | A13 | FCC | FCC | b/g/n/a/ac/ax |
| PF | French Polynesia | 0x3A | G2 | A2 | ETSI | ETSI | b/g/n/a/ac/ax |
| PG | Papua New Guinea | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| PH | Philippines | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| PK | Pakistan | 0x51 | G1 | A7 | ETSI | ETSI | b/g/n/a/ac/ax |
| PL | Poland | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| PM | Saint Pierre and Miquelon | 0x3A | G2 | A2 | ETSI | ETSI | b/g/n/a/ac/ax |
| PR | Puerto Rico | 0x76 | G2 | A13 | FCC | FCC | b/g/n/a/ac/ax |
| PS | Palestine, State of | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| PT | Portugal | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| PW | Palau | 0x76 | G2 | A13 | FCC | FCC | b/g/n/a/ac/ax |
| PY | Paraguay | 0x76 | G2 | A13 | FCC | FCC | b/g/n/a/ac/ax |
| QA | Qatar | 0x5E | G2 | A3 | QATAR | WW | b/g/n/a/ac/ax |
| RE | Réunion | 0x3A | G2 | A2 | ETSI | ETSI | b/g/n/a/ac/ax |
| RO | Romania | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| RS | Serbia | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| RU | Russian Federation | 0x09 | G2 | A10 | ETSI | ETSI | b/g/n/a/ac/ax |
| RW | Rwanda | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| SA | Saudi Arabia | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| SB | Solomon Islands | 0x3A | G2 | A2 | ETSI | ETSI | b/g/n/a/ac/ax |
| SC | Seychelles | 0x76 | G2 | A13 | FCC | FCC | b/g/n/a/ac/ax |
| SE | Sweden | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| SG | Singapore | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| SH | Saint Helena, Ascension and Tristan da Cunha | 0x3A | G2 | A2 | ETSI | ETSI | b/g/n/a/ac/ax |
| SI | Slovenia | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| SJ | Svalbard and Jan Mayen | 0x3A | G2 | A2 | ETSI | ETSI | b/g/n/a/ac/ax |
| SK | Slovakia | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| SL | Sierra Leone | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| SM | San Marino | 0x3A | G2 | A2 | ETSI | ETSI | b/g/n/a/ac/ax |
| SN | Senegal | 0x3A | G2 | A2 | ETSI | ETSI | b/g/n/a/ac/ax |
| SO | Somalia | 0x3A | G2 | A2 | ETSI | ETSI | b/g/n/a/ac/ax |
| SR | Suriname | 0x74 | G2 | A11 | FCC | FCC | b/g/n/a/ac/ax |
| ST | Sao Tome and Principe | 0x76 | G2 | A13 | FCC | FCC | b/g/n/a/ac/ax |
| SV | El Salvador | 0x76 | G2 | A13 | FCC | FCC | b/g/n/a/ac/ax |
| SX | Sint Maarten (Dutch part) | 0x76 | G2 | A13 | FCC | FCC | b/g/n/a/ac/ax |
| SZ | Eswatini | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| TC | Turks and Caicos Islands | 0x3A | G2 | A2 | ETSI | ETSI | b/g/n/a/ac/ax |
| TD | Chad | 0x3A | G2 | A2 | ETSI | ETSI | b/g/n/a/ac/ax |
| TF | French Southern Territories | 0x3A | G2 | A2 | ETSI | ETSI | b/g/n/a/ac/ax |
| TG | Togo | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| TH | Thailand | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| TJ | Tajikistan | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| TK | Tokelau | 0x03 | G2 | A16 | ACMA | ACMA | b/g/n/a/ac/ax |
| TM | Turkmenistan | 0x3A | G2 | A2 | ETSI | ETSI | b/g/n/a/ac/ax |
| TN | Tunisia | 0x04 | G2 | A19 | ETSI | ETSI | b/g/n/a/ac/ax |
| TO | Tonga | 0x3A | G2 | A2 | ETSI | ETSI | b/g/n/a/ac/ax |
| TR | Türkiye | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| TT | Trinidad and Tobago | 0x76 | G2 | A13 | FCC | FCC | b/g/n/a/ac/ax |
| TV | Tuvalu | 0x21 | G2 | - | ETSI | - | b/g/n |
| TW | Taiwan | 0x76 | G2 | A13 | FCC | FCC | b/g/n/a/ac/ax |
| TZ | Tanzania | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| UA | Ukraine | 0x5E | G2 | A3 | UKRAINE | WW | b/g/n/a/ac/ax |
| UG | Uganda | 0x3A | G2 | A2 | ETSI | ETSI | b/g/n/a/ac/ax |
| US | United States | 0x76 | G2 | A13 | FCC | FCC | b/g/n/a/ac/ax |
| UY | Uruguay | 0x30 | G1 | A5 | FCC | FCC | b/g/n/a/ac/ax |
| UZ | Uzbekistan | 0x3A | G2 | A2 | ETSI | ETSI | b/g/n/a/ac/ax |
| VA | Holy See (Vatican City State) | 0x3A | G2 | A2 | ETSI | ETSI | b/g/n/a/ac/ax |
| VC | Saint Vincent and the Grenadines | 0x76 | G2 | A13 | FCC | FCC | b/g/n/a/ac/ax |
| VE | Venezuela | 0x30 | G1 | A5 | FCC | FCC | b/g/n/a/ac/ax |
| VG | Virgin Islands, British | 0x76 | G2 | A13 | FCC | FCC | b/g/n/a/ac/ax |
| VI | Virgin Islands, U.S. | 0x76 | G2 | A13 | FCC | FCC | b/g/n/a/ac/ax |
| VN | Vietnam | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| VU | Vanuatu | 0x26 | G1 | A2 | ETSI | ETSI | b/g/n/a/ac/ax |
| WF | Wallis and Futuna | 0x3A | G2 | A2 | ETSI | ETSI | b/g/n/a/ac/ax |
| WS | Samoa | 0x76 | G2 | A13 | FCC | FCC | b/g/n/a/ac/ax |
| YE | Yemen | 0x3A | G2 | A2 | ETSI | ETSI | b/g/n/a/ac/ax |
| YT | Mayotte | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| ZA | South Africa | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| ZM | Zambia | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |
| ZW | Zimbabwe | 0x5E | G2 | A3 | ETSI | ETSI | b/g/n/a/ac/ax |

## Transmit power limits

The values are in dBm, conducted, **per transmit path** (RF chain), from the
power limit files listed under Sources.

* `1T`: one path transmits. All other columns are `2T`: both paths transmit,
  the value is the limit of each path.
* Total conducted power with two paths: value + 3 dB (10 log10 2). The
  "Total" columns of the 2.4 GHz table show it for the highest value.
* EIRP = total conducted power + antenna gain (dBi). The antenna gain of the
  internal antennas is not in the firmware or the flash and is not measured,
  so the EIRP of the device is not known. With TXBF the beamforming gain adds
  to the EIRP in the direction of the client; the files have lower TXBF
  values for most regulations for this reason.
* `a / b`: `a` without TXBF, `b` with TXBF (stock `txbf` = 1). One value: the
  same for both.
* `x-y`: the range over the channels of the column (band edge channels are
  lower). `(NA)`: some channels of the range have `NA`.
* `NA`: no limit from the table (see the rules above). `WW`: the lowest
  value of all columns, per channel.
* The power limit is an upper bound. The driver transmits at the lowest of
  the calibrated power (power by rate), the power limit and the user scale
  (`WLAN_RFPOWER_SCALE` / `WLAN1_RFPOWER_SCALE`); see the WiFi notes of
  `devices/dpn-fx3060v-b1/NOTES.md`.
* The stock firmware uses the FCC row (Country selection above). On the B1
  test unit the power limit is switched off by the efuse (Country code on
  NijikaWrt above).

### 2.4 GHz radio (`wlan1`)

Channels 1-13; 40 MHz: centre channels 3-11. Channel 14 (set G4, Japan
only): MKK, 802.11b CCK, 19.5 dBm.

| Regulation | 802.11b CCK 20 MHz, 1T | 802.11g OFDM 20 MHz | 802.11ax 20 MHz | 802.11ax 40 MHz | Total, 802.11ax 20 MHz | Total, 802.11ax 40 MHz |
|---|---|---|---|---|---|---|
| FCC | 14.5-20 | 11-20 | 11-20 | 10-17 | 23 | 20 |
| ETSI | 15 | 12 | 12 / 9 | 12 / 9 | 15 | 15 |
| MKK | 17.5 | 16.5 | 17 | 17 | 20 | 20 |
| IC | 14.5-20 | 11-20 | 11-20 | 10-17 | 23 | 20 |
| KCC | 17.5-18 | 16.5-17 | 15.5-16 | 16 | 19 | 19 |
| ACMA | 15 | 12 | 12 / 9 | 12 / 9 | 15 | 15 |
| CHILE | 14.5-17 | 11-13.5 | 11-13 / 10.5-11 | 10-14 / 10-11 | 16 | 17 |
| UKRAINE | 15 | 12 | 12 / 9 | 12 / 9 | 15 | 15 |
| MEXICO | 14.5-20 | 11-20 | 11-20 | 10-17 | 23 | 20 |
| CN | 15 | 12 | 12 / 9 | 12 / 9 | 15 | 15 |
| QATAR | 15 | 12 | 12 / 9 | 12 / 9 | 15 | 15 |
| UK | 15 | 12 | 12 / 9 | 12 / 9 | 15 | 15 |
| WW | 14.5-15 | 11-12 | 11-12 / 9 | 10-12 / 9 | 15 | 15 |

### 5 GHz radio (`wlan0`)

Columns: sub-bands by channel number. 40 MHz and 80 MHz: the channels whose
whole width lies in the sub-band. The 802.11a (OFDM) limits are in the files
and are not listed here. Total conducted power: value + 3 dB.

#### 802.11ax 20 MHz

| Regulation | 36-48 | 52-64 | 100-144 | 149-165 | 169-177 |
|---|---|---|---|---|---|
| FCC | 15-15.5 | 15.5 | 11.5-16 | 18 | 12-12.5 |
| ETSI | 13.5 / 10 | 13.5 / 10 | 13.5 (NA) / 10 (NA) | 4.5 / 1.5 | NA |
| MKK | 12.5-13.5 | 10.5-13.5 | 17 | NA | NA |
| IC | 9-9.5 / 10 | 13 / 10 | 11.5-16 (NA) | 18 | NA |
| KCC | 10-16 | 15.5 | 15.5-16 | 14 | NA |
| ACMA | 13.5 / 10 | 13.5 / 10 | 13.5-16 (NA) / 10-16 (NA) | 17.5 | NA |
| CN | 10 / 9 | 10 / 9 | NA | 17 / 13.5-15 | NA |
| UK | 13.5 / 10 | 13.5 / 10 | 13-13.5 / 10 | 13 / 10 | NA |
| WW | 9-9.5 / 9 | 10 / 9 | 11.5-13.5 / 10 | 4.5 / 1.5 | 12-12.5 |

#### 802.11ax 40 MHz

| Regulation | 36-48 | 52-64 | 100-144 | 149-165 | 169-177 |
|---|---|---|---|---|---|
| FCC | 13.5-17 | 13.5-17 | 14-17 | 17 | 15 |
| ETSI | 13.5 / 10 | 13.5 / 10 | 13.5 (NA) / 10 (NA) | 4.5 / 1.5 | NA |
| MKK | 12-13 | 13 | 16.5 | NA | NA |
| IC | 12 / 10 | 13 / 10 | 14-17 (NA) | 17 | NA |
| KCC | 13.5 | 13-16 | 13.5-16.5 | 14 | NA |
| ACMA | 13.5 / 10 | 13.5 / 10 | 13.5-16.5 (NA) / 10-16.5 (NA) | 16.5 | NA |
| CN | 10.5 | 10.5 | NA | 15.5-16.5 / 13-15 | NA |
| UK | 13.5 / 10 | 13.5 / 10 | 13-13.5 / 10 | 13 / 10 | NA |
| WW | 10.5 / 10 | 10.5 / 10 | 13-13.5 / 10 | 4.5 / 1.5 | 15 |

#### 802.11ax 80 MHz

| Regulation | 36-48 | 52-64 | 100-144 | 149-165 | 169-177 |
|---|---|---|---|---|---|
| FCC | 12 | 9.5 | 12.5-15.5 | 15 | 15.5 |
| ETSI | 13.5 / 10 | 13.5 / 10 | 13.5 (NA) / 10-10.5 (NA) | 4.5 / 1.5 | NA |
| MKK | 14 | 13.5 | 14-15 | NA | NA |
| IC | 11.5 / 10 | 9.5 | 12.5-15.5 (NA) | 15 | NA |
| KCC | 14 | 13 | 13.5-15 | 12.5 | NA |
| ACMA | 13.5 / 10 | 13.5 / 10 | 13.5-15 (NA) / 10-15 (NA) | 14.5 | NA |
| CN | 13 / 10.5 | 13 / 10.5 | NA | 15.5 / 10 | NA |
| UK | 13.5 / 10 | 13.5 / 10 | 13-13.5 / 10-10.5 | 13 / 10 | NA |
| WW | 11.5 / 10 | 9.5 | 12.5-13 / 10-10.5 | 4.5 / 1.5 | 15.5 |

#### 802.11ax 160 MHz

| Regulation | 36-64 (channel 50) | 100-128 (channel 114) | 149-177 (channel 163) |
|---|---|---|---|
| FCC | 8 | 9 | 11.5 |
| ETSI | 12.5 / 10.5 | 12.5 / 10.5 | NA |
| MKK | 9 | 12 | NA |
| IC | 11 | NA | NA |
| KCC | 12.5 | 12.5 | NA |
| ACMA | NA | NA | NA |
| CN | 13.5 / 10.5 | 13.5 / 10.5 | NA |
| UK | NA | NA | NA |
| WW | 8 | 9 | 11.5 |

### Notes

* FCC (the stock setting) on 5 GHz at 160 MHz: 8 dBm per path on
  channels 36-64 (11 dBm total), against 12 dBm (36-48) and 9.5 dBm (52-64)
  at 80 MHz. The B1 profile default is 160 MHz on 5 GHz
  (`DEVICE_WIFI_WIDTH`); 80 MHz gives a higher limit on 36-48.
* ETSI on 149-165: 4.5 dBm per path (1.5 dBm with TXBF). The ETSI countries
  with 5 GHz set A3 (most of Europe, India, Singapore, Thailand, Vietnam)
  have these channels at this level.
* 169-177 (Superchannel, plan `0x1B`, [WIFI.md](WIFI.md)): only the FCC
  column has values, 12-12.5 dBm per path at 20 MHz.
* The 2.4 GHz radio files also have 5 GHz tables, and the 5 GHz radio files
  2.4 GHz tables; each radio uses only the tables of its band.
