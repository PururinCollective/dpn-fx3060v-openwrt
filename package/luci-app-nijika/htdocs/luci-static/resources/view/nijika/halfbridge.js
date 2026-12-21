// SPDX-License-Identifier: Apache-2.0

'use strict';
'require view';
'require form';
'require poll';
'require ui';
'require nijika.common as nc';

/*
 * Network > PPPoE Half-Bridge: the settings and the status of the PPPoE
 * Half-Bridge role (rpcd halfbridge_get / halfbridge_set / halfbridge_clear,
 * /usr/lib/nijika/halfbridge.sh, /usr/libexec/nijika/halfbridge). The role
 * itself is set on Quick Setup > Device Role. Settings: the routed subnet
 * of the ISP (nijika.halfbridge.subnet: every address of it goes to LAN1,
 * with static leases), the DHCP lease time (nijika.halfbridge.lease_time),
 * IPv6 prefix delegation (nijika.halfbridge.ipv6) and Reconfigure
 * (nijika.halfbridge.reconfigure). The DHCP lease table and
 * the DHCPv6 prefix delegation table show the leases of LAN1; Clear Static
 * Leases lets new routers take the addresses and prefixes.
 */

var LEASE_TIMES = [ [ '300', _('5 minutes') ], [ '600', _('10 minutes') ],
	[ '1800', _('30 minutes') ], [ '3600', _('1 hour') ] ];

/* the checks of hb_subnet_check (halfbridge.sh): A.B.C.D/N, N 24-30, the
 * network address of the subnet */
function subnetCheck(v) {
	var m = /^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})\/(\d{1,2})$/.exec(v || ''),
	    o, n, ip, size, net;
	if (!m)
		return _('Expected A.B.C.D/N, e.g. 203.0.113.8/29');
	o = [ +m[1], +m[2], +m[3], +m[4] ];
	n = +m[5];
	if (o[0] > 255 || o[1] > 255 || o[2] > 255 || o[3] > 255)
		return _('Expected A.B.C.D/N, e.g. 203.0.113.8/29');
	if (n < 24 || n > 30)
		return _('The prefix length must be 24-30');
	ip = o[0] * 16777216 + o[1] * 65536 + o[2] * 256 + o[3];
	size = Math.pow(2, 32 - n);
	if (ip % size) {
		net = ip - ip % size;
		return _('The subnet is not aligned: the network address of /%d is %s').format(n,
			[ Math.floor(net / 16777216), Math.floor(net / 65536) % 256, Math.floor(net / 256) % 256, net % 256 ].join('.'));
	}
	return true;
}

function stateText(st) {
	if (!st.enabled)
		return _('Not the device role');
	switch (st.state) {
	case 'up': return _('Up');
	case 'down': return st.redial_wait ?
		_('Down (waiting for PPPoE Re-dial: LAN1 gets the address after it)') :
		_('Down (PPPoE not connected, LAN1 off)');
	default: return _('Stopped');
	}
}

return view.extend({
	load: function() {
		return L.resolveDefault(nc.callHalfbridgeGet(), {});
	},

	render: function(st) {
		var m, s, o, sub = st.subnet_config || '';

		this.st = st || {};
		this.data = {
			hb: { routed: sub ? '1' : '0', subnet: sub, lease_time: String(st.lease_time || 300),
				ipv6: st.ipv6 === false ? '0' : '1', reconfigure: st.reconfigure ? '1' : '0' }
		};

		m = new form.JSONMap(this.data, _('PPPoE Half-Bridge Configuration'),
			_('This page is used to configure the parameters for PPPoE Half-Bridge. This device keeps the PPPoE connection PON_0, with the hardware acceleration of the PPPoE and routing, and gives the PPPoE address by DHCP to the router on LAN1, as a /32 address with the gateway %s. The device role is set on Quick Setup > Device Role.').format(st.address || '198.51.100.1'));
		this.map = m;

		s = m.section(form.NamedSection, 'hb', 'hb', _('Settings'));

		o = s.option(form.Flag, 'routed', _('Routed Subnet'),
			_('This option is used when the ISP routes an IPv4 subnet to the PPPoE connection (for example /29 or /30). Every address of the subnet is given to the routers on LAN1 as well, with a static lease for each MAC address. Several routers can use LAN1 through a switch.'));
		o.rmempty = false;

		o = s.option(form.Value, 'subnet', _('Subnet'),
			_('Network address and prefix length, as the ISP gives them (A.B.C.D/N, N 24-30). A subnet that is not aligned is not used: the PPPoE address only.'));
		o.depends('routed', '1');
		o.placeholder = '203.0.113.8/29';
		o.validate = function(sid, v) {
			return subnetCheck(v);
		};

		o = s.option(form.ListValue, 'lease_time', _('Lease Time'),
			_('The time a router on LAN1 keeps its address. When a router is replaced (new MAC address), the new router receives the address after the lease of the old router expires. With a lease time longer than 10 minutes, click Clear Static Leases or reboot the device after a router is replaced.'));
		LEASE_TIMES.forEach(function(t) { o.value(t[0], t[1]); });

		o = s.option(form.Flag, 'ipv6', _('IPv6 Prefix Delegation'),
			_('This option gives the IPv6 prefix that the ISP delegates to the PPPoE connection to the router on LAN1 by DHCPv6 prefix delegation, with router advertisements from the gateway fe80::1. With a routed subnet, each router receives a part of the prefix. A router that requests an address receives one of its own prefix.'));
		o.rmempty = false;

		o = s.option(form.Flag, 'reconfigure', _('Use Reconfigure'),
			_('When PPPoE reconnects with a new address, or the ISP gives a new IPv6 prefix, this device tells the router on LAN1 to renew at once: DHCPv4 FORCERENEW (RFC 3203, with the nonce of RFC 6704) and DHCPv6 Reconfigure (RFC 8415), both signed with HMAC-MD5, as use-reconfigure=yes on a DHCP server of RouterOS. LAN1 stays on, also while PPPoE is down. The router must accept these messages, for example allow-reconfigure=yes on the DHCP and DHCPv6 clients of RouterOS. A router that did not ask for the nonce gets LAN1 off and on at once, and a router that does not renew within 8 seconds of the FORCERENEW gets LAN1 off and on, as without this option.'));
		o.rmempty = false;

		this.statusBox = E('div', {});
		this.leaseTable = E('table', { 'class': 'table' });
		this.lease6Table = E('table', { 'class': 'table' });
		this.update(this.st);

		/* the status and the lease table around the settings, again after
		 * each render of the map (Save renders it anew) */
		var self = this, renderContents = m.renderContents;
		m.renderContents = function() {
			return renderContents.apply(this, arguments).then(function(node) {
				var descr = node.querySelector('.cbi-map-descr'), at = descr ? descr.nextSibling : node.firstChild;
				if (!self.st.enabled)
					node.insertBefore(E('div', { 'class': 'alert-message notice' }, [
						_('PPPoE Half-Bridge is not the device role: the settings are used once it is set.'), ' ',
						E('a', { 'href': L.url('admin/quicksetup') }, _('Quick Setup > Device Role'))
					]), at);
				node.insertBefore(E('div', { 'class': 'cbi-section' }, [
					E('h3', {}, _('PPPoE Half-Bridge Status')), self.statusBox
				]), at);
				node.appendChild(E('div', { 'class': 'cbi-section' }, [
					E('h3', {}, _('DHCP Lease Table')),
					E('p', {}, _('This table shows the routers on LAN1 and the addresses they received.')),
					self.leaseTable
				]));
				node.appendChild(E('div', { 'class': 'cbi-section' }, [
					E('h3', {}, _('DHCPv6 Prefix Delegation Table')),
					E('p', {}, _('This table shows the routers on LAN1 and the IPv6 prefixes they received.')),
					self.lease6Table,
					E('div', { 'class': 'right' }, [
						E('button', {
							'class': 'cbi-button cbi-button-action',
							'click': ui.createHandlerFn(self, 'handleRefresh')
						}, _('Refresh')), ' ',
						E('button', {
							'class': 'cbi-button cbi-button-negative',
							'click': ui.createHandlerFn(self, 'handleClear')
						}, _('Clear Static Leases'))
					])
				]));
				return node;
			});
		};

		return m.render().then(L.bind(function(node) {
			poll.add(L.bind(this.handleRefresh, this), 5);
			return E([], [ nc.style(), node ]);
		}, this));
	},

	update: function(st) {
		var rows = [], sub, v6;

		if (st.subnet)
			sub = _('%s (in use)').format(st.subnet);
		else if (st.subnet_error)
			sub = _('Not used: %s. The PPPoE address only.').format(st.subnet_error);
		else
			sub = _('None (the PPPoE address only)');
		if (st.subnet_warning)
			sub += ' - ' + st.subnet_warning;
		if (st.ipv6 === false)
			v6 = _('Off');
		else if (st.ipv6_prefix)
			v6 = _('%s from the ISP, /%d to each router, gateway %s').format(st.ipv6_prefix, st.ipv6_length, st.ipv6_gateway || 'fe80::1');
		else
			v6 = _('None (no delegated prefix from the ISP)');

		[
			[ _('State'), stateText(st) ],
			[ _('PPPoE Address'), st.wan_ip || '-' ],
			[ _('ISP Gateway'), st.gateway || '-' ],
			[ _('Gateway on LAN1'), st.address || '198.51.100.1' ],
			[ _('Management Address'), _('%s from LAN1, %s from LAN2-LAN4').format(st.address || '198.51.100.1', st.lan_address || '-') ],
			[ _('Routed Subnet'), sub ],
			[ _('Addresses for LAN1'), (st.pool || []).join(', ') || '-' ],
			[ _('DHCP Server'), st.dhcp_running ? _('Running') : _('Stopped') ],
			[ _('IPv6 Prefix'), v6 ],
			[ _('DHCPv6 Server'), st.ipv6 === false ? '-' : (st.dhcp6_running ? _('Running') : _('Stopped')) ],
			[ _('Reconfigure'), st.reconfigure ? _('On (FORCERENEW, DHCPv6 Reconfigure; LAN1 stays on)') : _('Off (LAN1 off while PPPoE is down)') ]
		].forEach(function(r) {
			rows.push(E('tr', { 'class': 'tr' }, [
				E('td', { 'class': 'td left', 'width': '33%' }, r[0]),
				E('td', { 'class': 'td left' }, r[1])
			]));
		});
		if (st.enabled && st.pppoe === false)
			rows.push(E('tr', { 'class': 'tr' }, [
				E('td', { 'class': 'td left' }, _('Note')),
				E('td', { 'class': 'td left' }, _('PON_0 is not a PPPoE connection.'))
			]));
		L.dom.content(this.statusBox, E('table', { 'class': 'table' }, rows));

		rows = [ E('tr', { 'class': 'tr table-titles' }, [
			E('th', { 'class': 'th' }, _('Host Name')),
			E('th', { 'class': 'th' }, _('MAC Address')),
			E('th', { 'class': 'th' }, _('IP Address')),
			E('th', { 'class': 'th' }, _('Expires')),
			E('th', { 'class': 'th' }, _('Static'))
		]) ];
		(st.leases || []).forEach(function(l) {
			rows.push(E('tr', { 'class': 'tr' }, [
				E('td', { 'class': 'td' }, l.hostname || '-'),
				E('td', { 'class': 'td' }, (l.mac || '').toUpperCase()),
				E('td', { 'class': 'td' }, l.ip),
				E('td', { 'class': 'td' }, +l.expires > 0 ? '%t'.format(+l.expires) : '-'),
				E('td', { 'class': 'td' }, l.static ? _('Yes') : _('No'))
			]));
		});
		if (rows.length == 1)
			rows.push(E('tr', { 'class': 'tr placeholder' }, [
				E('td', { 'class': 'td', 'colspan': 5 }, E('em', {}, _('No router on LAN1 has an address.')))
			]));
		L.dom.content(this.leaseTable, rows);

		rows = [ E('tr', { 'class': 'tr table-titles' }, [
			E('th', { 'class': 'th' }, _('Prefix')),
			E('th', { 'class': 'th' }, _('Link-Local Address')),
			E('th', { 'class': 'th' }, _('DUID')),
			E('th', { 'class': 'th' }, _('Expires')),
			E('th', { 'class': 'th' }, _('Static'))
		]) ];
		(st.leases6 || []).forEach(function(l) {
			rows.push(E('tr', { 'class': 'tr' }, [
				E('td', { 'class': 'td' }, l.prefix),
				E('td', { 'class': 'td' }, l.link_local || '-'),
				E('td', { 'class': 'td' }, l.duid || '-'),
				E('td', { 'class': 'td' }, +l.expires > 0 ? '%t'.format(+l.expires) : '-'),
				E('td', { 'class': 'td' }, l.static ? _('Yes') : _('No'))
			]));
		});
		if (rows.length == 1)
			rows.push(E('tr', { 'class': 'tr placeholder' }, [
				E('td', { 'class': 'td', 'colspan': 5 }, E('em', {}, _('No router on LAN1 has a prefix.')))
			]));
		L.dom.content(this.lease6Table, rows);
	},

	handleRefresh: function() {
		return L.resolveDefault(nc.callHalfbridgeGet(), null).then(L.bind(function(st) {
			if (st && !st.error) {
				this.st = st;
				this.update(st);
			}
		}, this));
	},

	handleClear: function() {
		if (!confirm(_('The static leases and leases of LAN1 (IPv4 and IPv6) are cleared, and LAN1 goes down and up: the routers on LAN1 ask for an address and a prefix again and may receive others. Continue?')))
			return Promise.resolve();
		return nc.callHalfbridgeClear().then(L.bind(function(res) {
			if (res && res.error)
				throw new Error(res.error);
			ui.addNotification(null, E('p', _('Static leases of LAN1 cleared.')), 'info');
			return this.handleRefresh();
		}, this)).catch(function(e) {
			ui.addNotification(null, E('p', _('Clearing failed: %s').format(e.message || e)), 'danger');
		});
	},

	handleSave: function(ev) {
		var m = this.map;
		return m.save().then(function() {
			var routed = m.data.get('json', 'hb', 'routed') == '1',
			    subnet = routed ? (m.data.get('json', 'hb', 'subnet') || '') : '',
			    lt = +(m.data.get('json', 'hb', 'lease_time') || 300),
			    v6 = m.data.get('json', 'hb', 'ipv6') != '0',
			    rc = m.data.get('json', 'hb', 'reconfigure') == '1';
			if (routed && subnetCheck(subnet) !== true)
				throw new Error(subnetCheck(subnet));
			return nc.callHalfbridgeSet(undefined, subnet, lt, v6, rc);
		}).then(L.bind(function(res) {
			if (res && res.error)
				throw new Error(res.error);
			ui.addNotification(null, E('p', this.st.enabled ?
				_('PPPoE Half-Bridge settings saved; LAN1 restarts with them.') :
				_('PPPoE Half-Bridge settings saved.')), 'info');
			return res;
		}, this)).catch(function(e) {
			ui.addNotification(null, E('p', _('Saving failed: %s').format(e.message || e)), 'danger');
			throw e;
		});
	},

	handleSaveApply: function(ev) {
		return this.handleSave(ev);
	},

	handleReset: null
});
