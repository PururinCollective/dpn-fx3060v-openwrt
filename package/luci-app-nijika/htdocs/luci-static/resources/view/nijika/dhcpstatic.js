// SPDX-License-Identifier: Apache-2.0

'use strict';
'require view';
'require form';
'require ui';
'require nijika.common as nc';

/*
 * Network > DHCP Static Lease: the stock GUI's Services > DHCP >
 * MAC-Based Assignment (macIptbl.asp, formmacBase): the records of
 * MAC_BASE_DHCP_TBL (macAddr, ipAddr, Enabled, InstanceNum). The DHCP
 * server gives a host with the MAC address of an enabled record the
 * assigned IP address. Checked like the stock form: the address is in the
 * DHCP pool (the stock DHCP server deletes a record outside the pool when
 * it starts), it is not the LAN address, no MAC address or IP address twice.
 * Saving replaces the table (rpcd macbase_set) and restarts the DHCP server
 * like the stock page (restart_dhcp). The table size is the stock
 * configuration's (flash all, chain info; SDK: 8).
 */

var MAC_RE = /^[0-9a-f]{2}([:-]?)[0-9a-f]{2}(\1[0-9a-f]{2}){4}$/i;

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
			L.resolveDefault(nc.callMacbaseGet(), {}),
			L.resolveDefault(nc.callHostHints(), {})
		]);
	},

	render: function(data) {
		var mb = data[0] || {}, hints = data[1] || {}, self = this, m, s, o;
		var recs = (mb.chain && mb.chain.records) || [];

		this.info = mb;
		this.max = +mb.max || 0;
		this.lo = ip4num(mb.pool_start);
		this.hi = ip4num(mb.pool_end);

		var json = {
			global: {},
			lease: recs.map(function(r) {
				return {
					enable: r.Enabled == '0' ? '0' : '1',
					mac: macText(r.macAddr),
					ip: r.ipAddr || '',
					inst: String(+r.InstanceNum || 0)
				};
			})
		};

		m = new form.JSONMap(json, _('MAC-Based Assignment'),
			_('This page is used to configure the static IP base on MAC Address. You can assign/delete the static IP. The Host MAC Address, please input a string with hex number. Such as 00:D0:59:C6:12:43. The Assigned IP Address, please input a string with digit. Such as 192.168.0.100 .'));
		this.map = m;

		s = m.section(form.NamedSection, 'global', 'global');
		o = s.option(form.DummyValue, '_mode', _('DHCP Mode'));
		o.cfgvalue = function() {
			return { '0': _('NONE'), '1': _('DHCP Relay'), '2': _('DHCP Server'), '3': _('DHCP Client') }[mb.mode] || mb.mode || '-';
		};
		o = s.option(form.DummyValue, '_pool', _('IP Pool Range'));
		o.cfgvalue = function() {
			return (mb.pool_start && mb.pool_end) ? '%s - %s'.format(mb.pool_start, mb.pool_end) : '-';
		};
		o = s.option(form.DummyValue, '_count', _('Entries'));
		o.cfgvalue = function() {
			var used = m.data.sections('json', 'lease').length;
			return self.max ? _('%d of %d').format(used, self.max) : String(used);
		};

		s = m.section(form.GridSection, 'lease', _('MAC-Based Assignment Table'),
			mb.mode != null && mb.mode != '2' ? _('The DHCP server is off (LAN > DHCP server): the entries apply when it is on.') : null);
		s.anonymous = true;
		s.addremove = true;
		s.sortable = false;
		s.nodescriptions = true;
		s.addbtntitle = _('Assign IP');
		/* "inst" (InstanceNum) is no option: the JSON row keeps it as loaded,
		 * a new row has none */
		/* JSONMap names array rows by position and new rows by count, which
		 * collide ("lease1"): give a new entry a name of its own */
		s.handleAdd = function(ev) {
			return form.GridSection.prototype.handleAdd.call(this, ev, 'new%d'.format(Date.now()));
		};
		s.renderSectionAdd = function() {
			var node = form.GridSection.prototype.renderSectionAdd.apply(this, arguments);
			if (self.max && m.data.sections('json', 'lease').length >= self.max)
				node.querySelectorAll('button, input').forEach(function(b) { b.disabled = true; });
			return node;
		};

		o = s.option(form.Flag, 'enable', _('Enable'));
		o.default = '1';
		o.rmempty = false;

		o = s.option(form.Value, 'mac', _('MAC Address') + ' *');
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

		o = s.option(form.Value, 'ip', _('Assigned IP Address') + ' *');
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

		return m.render();
	},

	handleSave: function() {
		var self = this, m = this.map;
		return m.save().then(function() {
			var seen = {};
			var leases = m.data.sections('json', 'lease').map(function(r) {
				var mac = macHex(r.mac), ip = String(r.ip || '').trim();
				if (seen[mac] || seen[ip])
					throw new Error(_('%s: This static ip configuration already exists!').format(macText(mac)));
				seen[mac] = seen[ip] = true;
				return { enable: r.enable == '0' ? 0 : 1, mac: mac, ip: ip, inst: +r.inst || 0 };
			});
			if (self.max && leases.length > self.max)
				throw new Error(_('Error! Table Full.'));
			return nc.callMacbaseSet(leases).then(function(r) {
				if (!r || r.error)
					throw new Error((r && r.error) || '?');
				ui.addNotification(null, E('p', nc.applyText(r, _('DHCP static leases saved.'))), 'info');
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
