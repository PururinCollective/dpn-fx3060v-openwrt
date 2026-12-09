// SPDX-License-Identifier: Apache-2.0

'use strict';
'require view';
'require form';
'require uci';
'require ui';
'require nijika.common as nc';

/* Countries of the rtk_wifi6 driver (stock V1.1.2 and V2.0.6, 238 entries,
 * docs/WIFI-COUNTRY.md): code:name */
var COUNTRIES = (
	'AD:Andorra,AE:United Arab Emirates,AF:Afghanistan,AG:Antigua and Barbuda,AI:Anguilla,AL:Albania,' +
	'AM:Armenia,AN:Netherlands Antilles,AO:Angola,AQ:Antarctica,AR:Argentina,AS:American Samoa,' +
	'AT:Austria,AU:Australia,AW:Aruba,AZ:Azerbaijan,BA:Bosnia and Herzegovina,BB:Barbados,' +
	'BD:Bangladesh,BE:Belgium,BF:Burkina Faso,BG:Bulgaria,BH:Bahrain,BI:Burundi,BJ:Benin,BM:Bermuda,' +
	'BN:Brunei Darussalam,BO:Bolivia,BR:Brazil,BS:Bahamas,BT:Bhutan,BV:Bouvet Island,BW:Botswana,' +
	'BY:Belarus,BZ:Belize,CA:Canada,CC:Cocos (Keeling) Islands,' +
	'CD:Congo The Democratic Republic of the,CF:Central African Republic,CG:Congo,CH:Switzerland,' +
	'CI:Côte d\'Ivoire,CK:Cook Islands,CL:Chile,CM:Cameroon,CN:China,CO:Colombia,CR:Costa Rica,' +
	'CV:Cabo Verde,CX:Christmas Island,CY:Cyprus,CZ:Czechia,DE:Germany,DJ:Djibouti,DK:Denmark,' +
	'DM:Dominica,DO:Dominican Republic,DZ:Algeria,EC:Ecuador,EE:Estonia,EG:Egypt,EH:Western Sahara,' +
	'ER:Eritrea,ES:Spain,ET:Ethiopia,FI:Finland,FJ:Fiji,FK:Falkland Islands (Malvinas),' +
	'FM:Micronesia Federated States of,FO:Faroe Islands,FR:France,GA:Gabon,GB:United Kingdom,' +
	'GD:Grenada,GE:Georgia,GF:French Guiana,GG:Guernsey,GH:Ghana,GI:Gibraltar,GL:Greenland,GM:Gambia,' +
	'GN:Guinea,GP:Guadeloupe,GQ:Equatorial Guinea,GR:Greece,' +
	'GS:South Georgia and the South Sandwich Islands,GT:Guatemala,GU:Guam,GW:Guinea-Bissau,GY:Guyana,' +
	'HK:Hong Kong,HM:Heard Island and McDonald Islands,HN:Honduras,HR:Croatia,HT:Haiti,HU:Hungary,' +
	'ID:Indonesia,IE:Ireland,IL:Israel,IM:Isle of Man,IN:India,IO:British Indian Ocean Territory,' +
	'IQ:Iraq,IR:Iran,IS:Iceland,IT:Italy,JE:Jersey,JM:Jamaica,JO:Jordan,JP:Japan,KE:Kenya,' +
	'KG:Kyrgyzstan,KH:Cambodia,KI:Kiribati,KM:Comoros,KN:Saint Kitts and Nevis,KR:South Korea,' +
	'KW:Kuwait,KY:Cayman Islands,KZ:Kazakhstan,LA:Laos,LB:Lebanon,LC:Saint Lucia,LI:Liechtenstein,' +
	'LK:Sri Lanka,LR:Liberia,LS:Lesotho,LT:Lithuania,LU:Luxembourg,LV:Latvia,LY:Libya,MA:Morocco,' +
	'MC:Monaco,MD:Moldova,ME:Montenegro,MF:Saint Martin (French part),MG:Madagascar,' +
	'MH:Marshall Islands,MK:North Macedonia,ML:Mali,MM:Myanmar,MN:Mongolia,MO:Macao,' +
	'MP:Northern Mariana Islands,MQ:Martinique,MR:Mauritania,MS:Montserrat,MT:Malta,MU:Mauritius,' +
	'MV:Maldives,MW:Malawi,MX:Mexico,MY:Malaysia,MZ:Mozambique,NA:Namibia,NC:New Caledonia,NE:Niger,' +
	'NF:Norfolk Island,NG:Nigeria,NI:Nicaragua,NL:Netherlands,NO:Norway,NP:Nepal,NR:Nauru,NU:Niue,' +
	'NZ:New Zealand,OM:Oman,PA:Panama,PE:Peru,PF:French Polynesia,PG:Papua New Guinea,PH:Philippines,' +
	'PK:Pakistan,PL:Poland,PM:Saint Pierre and Miquelon,PR:Puerto Rico,PS:Palestine State of,' +
	'PT:Portugal,PW:Palau,PY:Paraguay,QA:Qatar,RE:Réunion,RO:Romania,RS:Serbia,RU:Russian Federation,' +
	'RW:Rwanda,SA:Saudi Arabia,SB:Solomon Islands,SC:Seychelles,SE:Sweden,SG:Singapore,' +
	'SH:Saint Helena Ascension and Tristan da Cunha,SI:Slovenia,SJ:Svalbard and Jan Mayen,SK:Slovakia,' +
	'SL:Sierra Leone,SM:San Marino,SN:Senegal,SO:Somalia,SR:Suriname,ST:Sao Tome and Principe,' +
	'SV:El Salvador,SX:Sint Maarten (Dutch part),SZ:Eswatini,TC:Turks and Caicos Islands,TD:Chad,' +
	'TF:French Southern Territories,TG:Togo,TH:Thailand,TJ:Tajikistan,TK:Tokelau,TM:Turkmenistan,' +
	'TN:Tunisia,TO:Tonga,TR:Türkiye,TT:Trinidad and Tobago,TV:Tuvalu,TW:Taiwan,TZ:Tanzania,UA:Ukraine,' +
	'UG:Uganda,US:United States,UY:Uruguay,UZ:Uzbekistan,VA:Holy See (Vatican City State),' +
	'VC:Saint Vincent and the Grenadines,VE:Venezuela,VG:Virgin Islands British,' +
	'VI:Virgin Islands U.S.,VN:Vietnam,VU:Vanuatu,WF:Wallis and Futuna,WS:Samoa,YE:Yemen,YT:Mayotte,' +
	'ZA:South Africa,ZM:Zambia,ZW:Zimbabwe'
).split(',');

return view.extend({
	load: function() {
		return L.resolveDefault(nc.callCpuStatus(), {});
	},

	render: function(cpu) {
		var m, s, o;

		cpu = cpu || {};

		m = new form.Map('nijika', _('NijikaWrt Settings'),
			_('This page is used to configure how OpenWrt and the stock Realtek vendor stack (the <code>/rtk</code> chroot) work together.'));

		s = m.section(form.NamedSection, 'vendor', 'vendor', _('Vendor stack'));

		o = s.option(form.ListValue, 'boa', _('Stock D-Link web GUI (ports 8080, 443)'),
			_('The stock web server (boa) always runs, the stock stack needs it (it starts the VoIP configuration server, among others). This only decides who may open its GUI: the router itself (reach it with <code>ssh -L 8080:127.0.0.1:8080</code>) or the whole LAN.'));
		o.value('hidden', _('Router only (hidden)'));
		o.value('lan', _('Reachable from the LAN'));
		o.default = 'hidden';

		o = s.option(form.Flag, 'live_apply', _('Live apply'),
			_('Apply stock configuration changes (Quick Setup, MIB editor, <code>/etc/config/rtk</code>, SPI firewall) to the running stack the way the stock web GUI does, instead of waiting for a reboot. WAN, firewall, LAN, WiFi, GPON registration and VoIP are covered.'));
		o.default = '1';
		o.rmempty = false;

		o = s.option(form.Flag, 'console', _('Vendor boot output on console'),
			_('Show the stock boot messages on the serial console. When off they go to the system log (<code>logread -e rtk</code>). Applies on next boot.'));
		o.default = '1';

		o = s.option(form.ListValue, 'stock_log', _('Stock services in the system log'),
			_('Syslog messages of the stock services shown in <code>logread</code> / Status &gt; System Log, up to this level. The stock firmware keeps notice and up; info and debug include about a line a second from the VoIP stack. Applies on next boot.'));
		o.value('3', _('Errors'));
		o.value('4', _('Warnings'));
		o.value('5', _('Notices (stock default)'));
		o.value('6', _('Info'));
		o.value('7', _('Debug (everything)'));
		o.default = '5';

		o = s.option(form.Flag, 'inetd', _('Stock telnet (inetd)'),
			_('Telnet on port 23 into the stock shell. SSH (dropbear) is always provided by OpenWrt.'));
		o.default = '0';

		o = s.option(form.Flag, 'tr069', _('Stock TR-069 client'),
			_('The ISP\'s auto-configuration server (ACS) can change the stock configuration through it: WAN, WiFi, VoIP, firmware. Off under NijikaWrt; the TR-069 WAN connection still comes up and gets its address. The stock GUI\'s TR-069 settings, which the stock firmware bank uses, are left as they are. Applied at once.'));
		o.default = '0';
		o.rmempty = false;

		o = s.option(form.Flag, 'snmp', _('Stock SNMP agent'),
			_('The stock snmpd (UDP 161), as configured on the stock GUI\'s SNMP page. Off under NijikaWrt; the stock settings are left as they are. Applied at once.'));
		o.default = '0';
		o.rmempty = false;

		o = s.option(form.Flag, 'lan_mgmt', _('Keep LuCI/SSH reachable from LAN'),
			_('Adds accept rules for TCP 22 and 80 on the LAN bridge to the stock iptables ruleset.'));
		o.default = '1';

		o = s.option(form.Value, 'lan_ifname', _('LAN bridge'));
		o.default = 'br0';
		o.depends('lan_mgmt', '1');

		s = m.section(form.NamedSection, 'firewall', 'firewall', _('Stock SPI firewall'),
			_('The <em>SPI Firewall</em> switches of the stock GUI (Firewall &gt; IPv4/IPv6 Port Filtering): the default action of the stock forwarding filter. <em>Off</em> allows new connections both ways, <em>On</em> drops new incoming ones (stock default; outgoing stays allowed). NijikaWrt writes them to the stock configuration at every boot; a change here is applied at once (with live apply on). The router\'s own services (LuCI, SSH, stock GUI) are guarded by separate rules either way. The stock configuration is shared with the stock firmware bank.'));
		o = s.option(form.ListValue, 'spi_ipv4', _('IPv4'),
			_('Unsolicited incoming IPv4 connections still need a port forward or DMZ (NAT).'));
		o.value('off', _('Off'));
		o.value('on', _('On (stock default)'));
		o.value('keep', _('Keep stock GUI value'));
		o.default = 'off';
		o = s.option(form.ListValue, 'spi_ipv6', _('IPv6'),
			_('IPv6 has no NAT: when off, every LAN device with a public IPv6 address is reachable from the internet and only its own firewall protects it.'));
		o.value('off', _('Off'));
		o.value('on', _('On (stock default)'));
		o.value('keep', _('Keep stock GUI value'));
		o.default = 'off';

		o = s.option(form.Flag, 'wan_ping', _('Answer ping from the internet'),
			_('The stock remote access settings drop ping (ICMP echo) from the WAN. On: the router answers it, IPv4 and IPv6, at most 10 a second, so path MTU and reachability checks from outside work. The stock configuration is not changed. Applied at once.'));
		o.default = '1';
		o.rmempty = false;

		s = m.section(form.NamedSection, 'announce', 'announce', _('Neighbor Discovery'),
			_('This section is used to configure the LLDP and MikroTik MNDP announcements sent out of each LAN port every 30 seconds. The switch or router on a port lists this router as a neighbor with its LAN IP addresses, MAC address, host name, firmware version and model, also when its IP address is in another subnet.'));

		o = s.option(form.Flag, 'lldp', _('LLDP'),
			_('IEEE 802.1AB Link Layer Discovery Protocol, read by managed switches and routers.'));
		o.default = '1';
		o.rmempty = false;

		o = s.option(form.Flag, 'mndp', _('MNDP'),
			_('MikroTik Neighbor Discovery Protocol, shown by Winbox and RouterOS IP &gt; Neighbors.'));
		o.default = '1';
		o.rmempty = false;

		o = s.option(form.DynamicList, 'port', _('Ports'),
			_('LAN interfaces the announcements are sent out of, as <code>interface</code> or <code>interface=label</code> (the label is the LLDP port description). Empty: every LAN port.'));
		o.placeholder = 'eth0.2=LAN1';
		o.datatype = 'string';

		s = m.section(form.NamedSection, 'banner', 'banner', _('Login banner'));
		o = s.option(form.ListValue, 'animate', _('Animation'));
		o.value('always', _('Always (takes a moment on the 115200 baud serial console)'));
		o.value('ssh', _('SSH/telnet sessions only'));
		o.value('never', _('Never'));
		o.default = 'always';
		o = s.option(form.ListValue, 'color', _('Colours'));
		o.value('auto', _('Auto-detect'));
		o.value('truecolor', _('24-bit truecolor'));
		o.value('256', _('256 colours'));
		o.value('16', _('16 colours'));
		o.value('none', _('Monochrome'));

		s = m.section(form.NamedSection, 'pon', 'pon', _('PON status'));
		o = s.option(form.Value, 'cache_ttl', _('Cache lifetime (s)'),
			_('PON/ONT status is read from the stock tools (diag, omcicli) only when LuCI, <code>nijika info</code> or the login banner asks for it, and reused for this many seconds. Nothing polls in the background.'));
		o.datatype = 'range(1,300)';
		o.default = '5';

		s = m.section(form.NamedSection, 'cpu', 'cpu', _('CPU Clock'),
			_('This section is used to configure the clock of the four CPU cores (one clock for all). The speeds are those of the stock device tree; the core voltage is the same at every speed. The SoC has no thermal limit: nothing slows the CPU down when it is hot. A speed above the default must run for 5 minutes; when the router stops or restarts before, the next boot returns to the default speed. Applied at once.'));

		o = s.option(form.DummyValue, '_cpu_state', _('Current clock'));
		o.cfgvalue = function() {
			if (!cpu.supported)
				return _('Not supported by this kernel');
			var t = '%d MHz'.format(cpu.cur);
			if (cpu.temp != null)
				t += ', ' + _('temperature %s °C').format(cpu.temp);
			if (cpu.trial)
				t += ', ' + _('on trial (kept after 5 minutes of uptime)');
			return t;
		};

		o = s.option(form.ListValue, 'freq', _('CPU clock'),
			_('Default is the speed the router boots with. Speeds above it run the CPU beyond the speed the device is shipped with and are not tested on every unit.'));
		o.value('default', cpu.boot ? _('Default (%d MHz)').format(cpu.boot) : _('Default'));
		(cpu.available || []).slice().sort(function(a, b) { return a - b; }).forEach(function(f) {
			o.value(String(f), (cpu.boot && f > cpu.boot) ? _('%d MHz (above the default)').format(f) : '%d MHz'.format(f));
		});
		o.default = 'default';
		o.readonly = !cpu.supported;

		s = m.section(form.NamedSection, 'wifi', 'wifi', _('Wireless Experimental'),
			_('This section is used to configure the country code of the WiFi driver (rtk_wifi6) for each radio. The country selects the channel list of the radio; the transmit power regulation of the driver stays FCC. The code replaces the country of the stock configuration (flash) that hostapd sets at every WiFi start, and is written to the driver at once when changed, without a WiFi restart. Stock default: the country of the stock configuration. Countries, channels and power limits: docs/WIFI-COUNTRY.md. The radio regulations of the country of use apply.'));

		[ [ 'country_wlan1', _('2.4 GHz country (wlan1)'), 'AU' ],
		  [ 'country_wlan0', _('5 GHz country (wlan0)'), 'US' ] ].forEach(function(c) {
			o = s.option(form.ListValue, c[0], c[1]);
			o.value('default', _('Stock default (flash country)'));
			COUNTRIES.forEach(function(e) {
				var i = e.indexOf(':');
				o.value(e.substring(0, i), '%s - %s'.format(e.substring(0, i), e.substring(i + 1)));
			});
			o.default = c[2];
			o.rmempty = false;
		});

		s = m.section(form.NamedSection, 'ui', 'ui', _('Developer options'));
		o = s.option(form.Flag, 'developer', _('Enable'),
			_('Shows expert pages and settings: PON > ONT Identity (how the ONT presents itself to the OLT), Superchannel in Network > Wireless.'));
		o.default = '0';
		o.rmempty = false;

		return m.render();
	},

	/* The menu is cached by LuCI (server and browser): rebuild it, and
	 * reload once the change is applied so PON > ONT Identity shows up or
	 * goes away. */
	handleSaveApply: function(ev, mode) {
		var before = uci.get('nijika', 'ui', 'developer') || '0';
		document.addEventListener('uci-applied', function() {
			ui.menu.flushCache();
			if ((uci.get('nijika', 'ui', 'developer') || '0') != before)
				window.setTimeout(function() { location.reload(); }, 1000);
		}, { once: true });
		return this.super('handleSaveApply', [ ev, mode ]);
	}
});
