// SPDX-License-Identifier: Apache-2.0

'use strict';
'require view';
'require form';
'require poll';
'require ui';
'require nijika.common as nc';

/*
 * LAN, as the stock GUI's Setup > LAN Interface Settings
 * (formTcpipLanSetup) and Services > DHCP (formDhcpd): router address,
 * secondary address, LAN ports, IGMP snooping, LAN <-> WiFi blocking, DHCP
 * server. Saved and applied like the stock pages (restart_lanip,
 * restart_dhcp, restart_ethernet, rtk_multicast_snooping, setup_wlan_block;
 * see docs/BOA.md).
 *
 * An EasyMesh agent (mesh node, DHCP_MODE 3): the LAN is a DHCP client of
 * the controller LAN, set with the role (Quick Setup, Network > Wireless >
 * EasyMesh); the DHCP mode is shown read-only.
 *
 * The DHCP lease tab: the stock Active DHCP Clients table (dhcptbl.asp,
 * dhcpClientList: the leases of the stock DHCP server, rpcd dhcp_clients)
 * and the stock MAC-Based Assignment table (macIptbl.asp, formmacBase:
 * MAC_BASE_DHCP_TBL, rpcd macbase_get / macbase_set). The DHCP server gives
 * a host with the MAC address of an enabled record the assigned IP address.
 * Checked like the stock form: the address is in the DHCP pool (the stock
 * DHCP server deletes a record outside the pool when it starts), it is not
 * the LAN address, no MAC address or IP address twice. The table size is
 * the stock configuration's (flash all, chain info; SDK: 8).
 */

var PORTS = 4;
var KEYS = [
	'LAN_IP_ADDR', 'LAN_SUBNET', 'LAN_ENABLE_IP2', 'LAN_IP_ADDR2', 'LAN_SUBNET2',
	'MP_MODE', 'WLAN_BLOCK_ETH2WIR',
	'DHCP_MODE', 'LAN_DHCP_POOL_START', 'LAN_DHCP_POOL_END', 'LAN_DHCP_LEASE',
	'LAN_DHCP_GATEWAY', 'LAN_DHCP_DOMAIN'
];
for (var i = 0; i < PORTS; i++)
	KEYS.push('SW_PORT_TBL.%d.Enable'.format(i));

/* MP_MODE bit 2 (MP_IGMP_SHIFT): IGMP/MLD snooping */
var MP_IGMP = 4;

var MAC_RE = /^[0-9a-f]{2}([:-]?)[0-9a-f]{2}(\1[0-9a-f]{2}){4}$/i;

/* expires of a lease without end (udhcpd) */
var INFINITE = 4294967295;

function ip4num(s) {
	var m = String(s || '').match(/^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$/);
	if (!m || m.slice(1).some(function(o) { return +o > 255; }))
		return null;
	return ((+m[1] * 256 + +m[2]) * 256 + +m[3]) * 256 + +m[4];
}

/* 12 hex digits (flash) -> 00:d0:59:c6:12:43 */
function macText(v) {
	v = String(v || '').replace(/[^0-9a-fA-F]/g, '').toLowerCase();
	return v.length == 12 ? v.match(/../g).join(':') : v;
}

function macHex(v) {
	return String(v || '').replace(/[:-]/g, '').toLowerCase();
}

return view.extend({
	load: function() {
		return Promise.all([
			nc.callMibGet(KEYS),
			L.resolveDefault(nc.callMacbaseGet(), {}),
			L.resolveDefault(nc.callHostHints(), {}),
			L.resolveDefault(nc.callDhcpClients(), {})
		]);
	},

	render: function(data) {
		var m, s, o, ss, self = this;
		var mb = data[1] || {}, hints = data[2] || {};
		var recs = (mb.chain && mb.chain.records) || [];

		this.orig = data[0] || {};
		this.hints = hints;
		this.max = +mb.max || 0;
		this.lo = ip4num(mb.pool_start);
		this.hi = ip4num(mb.pool_end);
		this.origLeases = recs.map(function(r) {
			return { enable: r.Enabled == '0' ? 0 : 1, mac: macHex(r.macAddr), ip: r.ipAddr || '', inst: +r.InstanceNum || 0 };
		});

		m = new form.JSONMap({
			lan: Object.assign({}, this.orig),
			lease: this.origLeases.map(function(r) {
				return { enable: String(r.enable), mac: macText(r.mac), ip: r.ip, inst: String(r.inst) };
			})
		}, _('LAN Interface Settings'),
			_('This page is used to configure the LAN interface of the device. A change applies at once, as on the stock GUI. After a change of the router address, open LuCI at the new address.'));
		this.map = m;

		s = m.section(form.NamedSection, 'lan', 'lan');
		s.tab('lan', _('LAN'));
		s.tab('dhcp', _('DHCP server'));
		s.tab('lease', _('DHCP lease'));

		o = s.taboption('lan', form.Value, 'LAN_IP_ADDR', _('Router address'));
		o.datatype = 'ip4addr';
		o.rmempty = false;
		o = s.taboption('lan', form.Value, 'LAN_SUBNET', _('Netmask'));
		o.datatype = 'ip4addr';
		o.rmempty = false;

		o = s.taboption('lan', form.Flag, 'LAN_ENABLE_IP2', _('Secondary address'));
		o.rmempty = false;
		o = s.taboption('lan', form.Value, 'LAN_IP_ADDR2', _('Secondary router address'));
		o.datatype = 'ip4addr';
		o.depends('LAN_ENABLE_IP2', '1');
		o = s.taboption('lan', form.Value, 'LAN_SUBNET2', _('Secondary netmask'));
		o.datatype = 'ip4addr';
		o.depends('LAN_ENABLE_IP2', '1');

		/* SW_PORT_TBL.<n>.Enable: the dots stay out of the option names */
		for (var p = 0; p < PORTS; p++) {
			o = s.taboption('lan', form.Flag, '_port' + p, _('Port LAN %d').format(p + 1));
			o.rmempty = false;
			o.key = 'SW_PORT_TBL.%d.Enable'.format(p);
			o.cfgvalue = function() { return self.orig[this.key] == '0' ? '0' : '1'; };
			o.write = function(sid, val) { this.map.data.set('json', sid, this.key, val); };
		}

		o = s.taboption('lan', form.Flag, '_snoop', _('IGMP/MLD snooping'),
			_('Multicast (IPTV) only to the ports that asked for it.'));
		o.rmempty = false;
		o.key = 'MP_MODE';
		o.cfgvalue = function() { return ((+self.orig.MP_MODE || 0) & MP_IGMP) ? '1' : '0'; };
		o.write = function(sid, val) {
			var mp = +self.orig.MP_MODE || 0;
			this.map.data.set('json', sid, 'MP_MODE', String(val == '1' ? (mp | MP_IGMP) : (mp & ~MP_IGMP)));
		};

		o = s.taboption('lan', form.Flag, 'WLAN_BLOCK_ETH2WIR', _('Block LAN <-> WiFi'),
			_('Wired and wireless devices cannot reach each other.'));
		o.rmempty = false;

		o = s.taboption('dhcp', form.ListValue, 'DHCP_MODE', _('Mode'));
		o.value('2', _('Server'));
		o.value('0', _('Off'));
		if (this.orig.DHCP_MODE == '3') {
			o.value('3', _('DHCP client (mesh node)'));
			o.readonly = true;
			o.description = _('This unit is a mesh node (EasyMesh agent): its LAN gets its address from the controller, and its DHCP server is off. The device role is set in Quick Setup.');
		} else if (this.orig.DHCP_MODE != null && !/^[02]$/.test(this.orig.DHCP_MODE))
			o.value(this.orig.DHCP_MODE, this.orig.DHCP_MODE == '1' ? _('Relay (set on the stock GUI)') : _('Other (%s)').format(this.orig.DHCP_MODE));
		o = s.taboption('dhcp', form.Value, 'LAN_DHCP_POOL_START', _('First address'),
			_('The DHCP server deletes a static lease (DHCP lease tab) outside the pool.'));
		o.datatype = 'ip4addr';
		o.depends('DHCP_MODE', '2');
		o = s.taboption('dhcp', form.Value, 'LAN_DHCP_POOL_END', _('Last address'));
		o.datatype = 'ip4addr';
		o.depends('DHCP_MODE', '2');
		o = s.taboption('dhcp', form.Value, 'LAN_DHCP_LEASE', _('Lease time (s)'), _('-1 = infinite'));
		o.datatype = 'or(range(60,999999999),"-1")';
		o.depends('DHCP_MODE', '2');
		o = s.taboption('dhcp', form.Value, 'LAN_DHCP_GATEWAY', _('Gateway'), _('Usually the router address.'));
		o.datatype = 'ip4addr';
		o.depends('DHCP_MODE', '2');
		o = s.taboption('dhcp', form.Value, 'LAN_DHCP_DOMAIN', _('Domain'));
		o.datatype = 'hostname';
		o.depends('DHCP_MODE', '2');

		/* DHCP lease, top: Active DHCP Clients (read only, refreshed) */
		o = s.taboption('lease', form.SectionValue, '_clients', form.NamedSection, '_clients', '_clients');
		o.subsection.render = function() {
			self.clientTable = E('table', { 'class': 'table' }, [
				E('tr', { 'class': 'tr table-titles' }, [
					E('th', { 'class': 'th' }, _('Host Name')),
					E('th', { 'class': 'th' }, _('IP Address')),
					E('th', { 'class': 'th' }, _('MAC Address')),
					E('th', { 'class': 'th' }, _('Expired Time')),
					E('th', { 'class': 'th cbi-section-actions' }, '')
				])
			]);
			self.updateClients(self.clients || data[3]);
			return E('div', { 'class': 'cbi-section' }, [
				E('h3', {}, _('Active DHCP Clients')),
				E('div', { 'class': 'cbi-section-descr' },
					_('This table shows the assigned IP address, MAC address and time expired for each DHCP leased client.')),
				self.clientTable
			]);
		};

		/* DHCP lease, bottom: MAC-Based Assignment Table */
		o = s.taboption('lease', form.SectionValue, '_leases', form.GridSection, 'lease', _('MAC-Based Assignment Table'),
			_('This page is used to configure the static IP base on MAC Address. You can assign/delete the static IP. The Host MAC Address, please input a string with hex number. Such as 00:D0:59:C6:12:43. The Assigned IP Address, please input a string with digit. Such as 192.168.0.100 .') +
			(this.max ? ' ' + _('The table holds %d entries.').format(this.max) : '') +
			(mb.mode != null && mb.mode != '2' ? ' ' + _('The DHCP server is off (DHCP server tab): the entries apply when it is on.') : ''));
		ss = o.subsection;
		this.leaseSection = ss;
		ss.anonymous = true;
		ss.addremove = true;
		ss.sortable = false;
		ss.nodescriptions = true;
		ss.addbtntitle = _('Assign IP');
		/* "inst" (InstanceNum) is no option: the JSON row keeps it as loaded,
		 * a new row has none */
		/* JSONMap names array rows by position and new rows by count, which
		 * collide ("lease1"): give a new entry a name of its own */
		ss.handleAdd = function(ev) {
			return form.GridSection.prototype.handleAdd.call(this, ev, 'new%d'.format(Date.now()));
		};
		ss.renderSectionAdd = function() {
			var node = form.GridSection.prototype.renderSectionAdd.apply(this, arguments);
			if (self.max && m.data.sections('json', 'lease').length >= self.max)
				node.querySelectorAll('button, input').forEach(function(b) { b.disabled = true; });
			return node;
		};

		o = ss.option(form.Flag, 'enable', _('Enable'));
		o.default = '1';
		o.rmempty = false;

		o = ss.option(form.Value, 'mac', _('MAC Address') + ' *');
		o.rmempty = false;
		Object.keys(hints).sort().forEach(function(mac) {
			var h = hints[mac] || {}, ip = (h.ipaddrs || h.ipv4 || [])[0];
			var label = [ h.name, ip ].filter(function(x) { return x; }).join(', ');
			o.value(mac.toLowerCase(), label ? '%s (%s)'.format(mac.toLowerCase(), label) : mac.toLowerCase());
		});
		o.validate = function(sid, v) {
			v = String(v || '').trim();
			if (!v)
				return _('Required');
			if (!MAC_RE.test(v))
				return _('Invalid MAC address. It should be in hex number (0-9 or a-f).');
			var h = macHex(v);
			if (h == '000000000000' || h == 'ffffffffffff' || (parseInt(h.substr(0, 2), 16) & 1))
				return _('Invalid MAC address!');
			return true;
		};

		o = ss.option(form.Value, 'ip', _('Assigned IP Address') + ' *');
		o.datatype = 'ip4addr("nomask")';
		o.rmempty = false;
		o.placeholder = mb.pool_start || '192.168.0.100';
		o.validate = function(sid, v) {
			if (!v)
				return _('Required');
			var n = ip4num(v);
			if (n == null)
				return true;	/* the datatype reports it */
			if (self.lo != null && self.hi != null && (n < self.lo || n > self.hi))
				return _('Invalid IP Address. It should be in IP pool range.');
			if (v == mb.lan_ip)
				return _('The static IP settings and lan IP is the same!');
			return true;
		};

		/* a hidden field keeps its value */
		s.children.forEach(function(c) { c.retain = true; });

		return m.render().then(function(node) {
			if (!self.polling) {
				self.polling = true;
				poll.add(L.bind(self.refreshClients, self), 5);
			}
			return node;
		});
	},

	refreshClients: function() {
		var self = this;
		if (!this.clientTable || !document.body.contains(this.clientTable))
			return Promise.resolve();
		return L.resolveDefault(nc.callDhcpClients(), null).then(function(r) {
			if (r)
				self.updateClients(r);
		});
	},

	/* static: the MAC address has a record in the table as loaded or edited */
	staticFor: function(mac) {
		var m = this.map, h = macHex(mac);
		return m.data.sections('json', 'lease').some(function(r) { return macHex(r.mac) == h; });
	},

	updateClients: function(r) {
		var self = this, hints = this.hints || {};
		this.clients = r;
		var rows = L.toArray((r || {}).clients).sort(function(a, b) {
			return (ip4num(a.ipaddr) || 0) - (ip4num(b.ipaddr) || 0);
		}).map(function(c) {
			var mac = String(c.macaddr || '').toLowerCase(), exp = +c.expires;
			var h = hints[mac.toUpperCase()] || hints[mac] || {};
			var stat = self.map && self.staticFor(mac);
			return [
				c.hostname || h.name || '-',
				c.ipaddr,
				mac,
				(exp == INFINITE || isNaN(exp)) ? _('Infinite') : '%t'.format(exp),
				stat ? E('em', {}, _('Static')) : E('button', {
					'class': 'btn cbi-button cbi-button-add',
					'title': _('Assign this IP address to this MAC address in the MAC-Based Assignment Table.'),
					'click': ui.createHandlerFn(self, 'handleAssign', mac, c.ipaddr)
				}, _('Assign IP'))
			];
		});
		if (this.clientTable)
			cbi_update_table(this.clientTable, rows, E('em', {}, _('NONE')));
	},

	/* a new MAC-Based Assignment entry from an active client */
	handleAssign: function(mac, ip) {
		var ss = this.leaseSection, m = this.map, sid;
		if (!ss)
			return;
		if (this.max && m.data.sections('json', 'lease').length >= this.max) {
			ui.addNotification(null, E('p', _('Error! Table Full.')), 'danger');
			return;
		}
		sid = m.data.add('json', 'lease', 'new%d'.format(Date.now()));
		m.data.set('json', sid, 'enable', '1');
		m.data.set('json', sid, 'mac', mac);
		m.data.set('json', sid, 'ip', ip);
		ss.addedSection = sid;
		return ss.renderMoreOptionsModal(sid);
	},

	/* the static leases of the form, checked as the stock form does; null
	 * when they are the ones loaded */
	leaseList: function() {
		var seen = {}, leases = this.map.data.sections('json', 'lease').map(function(r) {
			var mac = macHex(r.mac), ip = String(r.ip || '').trim();
			if (seen[mac] || seen[ip])
				throw new Error(_('%s: This static ip configuration already exists!').format(macText(mac)));
			seen[mac] = seen[ip] = true;
			return { enable: r.enable == '0' ? 0 : 1, mac: mac, ip: ip, inst: +r.inst || 0 };
		});
		if (this.max && leases.length > this.max)
			throw new Error(_('Error! Table Full.'));
		return JSON.stringify(leases) == JSON.stringify(this.origLeases) ? null : leases;
	},

	/* LAN keys of the form that differ from the loaded values */
	lanChanged: function() {
		var m = this.map, orig = this.orig;
		return m.children.some(function(s) {
			return s.section == 'lan' && s.children.some(function(o) {
				var k = o.key || o.option, v;
				if (KEYS.indexOf(k) < 0 || !o.isActive('lan'))
					return false;
				v = m.data.get('json', 'lan', k);
				return (v == null ? '' : String(v)) !== (orig[k] == null ? '' : String(orig[k]));
			});
		});
	},

	/* Static leases first, then the LAN settings. With both changed the
	 * leases are written without their own restart of the DHCP server: the
	 * LAN restart (restart_lanip, restart_dhcp) reads the new table. */
	handleSave: function() {
		var self = this, m = this.map;
		return m.save().then(function() {
			var leases = self.leaseList(), lan = self.lanChanged();
			if (!leases && !lan) {
				ui.addNotification(null, E('p', _('Nothing changed.')), 'info');
				return;
			}
			return Promise.resolve(leases && nc.callMacbaseSet(leases, !lan).then(function(r) {
				if (!r || r.error)
					throw new Error((r && r.error) || '?');
				if (!lan)
					ui.addNotification(null, E('p', nc.applyText(r, _('DHCP static leases saved.'))), 'info');
			})).then(function() {
				return lan ? nc.mibSave(m, 'lan', self.orig, KEYS,
					leases ? _('LAN settings and DHCP static leases saved.') : _('LAN settings saved.')) : true;
			}).then(function(r) {
				if (r)
					return nc.reloadView(self);
			});
		}).catch(function(e) {
			ui.addNotification(null, E('p', _('Saving failed: %s').format(e.message || e)), 'danger');
		});
	},

	handleSaveApply: function() {
		return this.handleSave();
	},

	handleReset: null
});
