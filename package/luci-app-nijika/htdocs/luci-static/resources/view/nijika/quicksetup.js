// SPDX-License-Identifier: Apache-2.0

'use strict';
'require view';
'require form';
'require ui';
'require nijika.common as nc';

/*
 * Quick Setup: device role, PON authentication, PPPoE Internet WAN, WiFi
 * and VoIP. Values are written to the stock MIB (flash set / voipflashcmd)
 * and applied to the running stock stack the way the stock GUI does
 * (rtk-apply); the GPON serial number takes effect after a reboot.
 *
 * Device role: Router is the EasyMesh controller role (or the role the
 * unit has, when it is not an agent), Mesh Node the EasyMesh agent role
 * (rpcd easymesh_set, as Network > Wireless > EasyMesh). A mesh node's LAN
 * is a DHCP client of the controller LAN, and the controller sets its
 * SSIDs, security and channels: the PON, Internet, WiFi and VoIP sections
 * are not shown for it. A role change is applied on its own; the other
 * sections are saved when the role stays Router.
 */

/* EasyMesh role -> device role */
function deviceRole(em) {
	return (em && em.role == 'agent') ? 'node' : 'router';
}

/* the sections of a router only: hidden while Mesh Node is selected */
function routerOnly(s) {
	var render = s.render;
	s.render = function() {
		return render.apply(this, arguments).then(function(node) {
			node.classList.add('nijika-router-only');
			return node;
		});
	};
	return s;
}

function showRouterOnly(show) {
	document.querySelectorAll('.nijika-router-only').forEach(function(el) {
		el.style.display = show ? '' : 'none';
	});
}

/* Form values of a WAN record, as shown before any edit. */
function wanFields(rec) {
	return {
		user: rec.pppUser || '', pass: rec.pppPasswd || '',
		vid: (rec.vlan == '1') ? (rec.vid || '0') : '0',
		prio: rec.vprio || '0', mtu: rec.MTU || ''
	};
}

return view.extend({
	load: function() {
		return Promise.all([
			nc.callQuickGet(),
			L.resolveDefault(nc.callEasymeshGet(), {}),
			L.resolveDefault(nc.callMibGet([ 'LAN_IP_ADDR' ]), {})
		]);
	},

	render: function(res) {
		var qs = res[0], em = res[1] || {}, lan = res[2] || {};

		if (!qs || qs.error)
			return E('p', { 'class': 'alert-message warning' }, (qs && qs.error) || _('Vendor stack not available'));

		var role = deviceRole(em), node = role == 'node';
		this.em = em;
		this.lanAddr = lan.LAN_IP_ADDR || '';

		/* Internet is WAN connection #0, as the ISP/stock default creates it. */
		var recs = (qs.wan && qs.wan.records) || [],
		    presets = qs.isp || [],
		    wan0 = recs[0],
		    cur = wanFields(wan0 || {});

		this.wan0 = wan0;
		this.orig = {
			ploam: qs.pon.ploam, loid: qs.pon.loid, loid_pw: qs.pon.loid_pw
		};

		var data = {
			role: { role: role, backhaul: /^[01]$/.test(em.backhaul) ? em.backhaul : '0' },
			pon: { sn: qs.pon.sn, ploam: qs.pon.ploam, loid: qs.pon.loid, loid_pw: qs.pon.loid_pw },
			wan: {
				isp: '',
				user: cur.user, pass: cur.pass, vid: cur.vid, prio: cur.prio, mtu: cur.mtu
			}
		};
		(qs.wifi || []).forEach(function(w) {
			data['wifi' + w.radio] = { ssid: w.ssid, key: w.key, band: w.band };
		});
		(qs.voip || []).forEach(function(v) {
			data['voip' + v.line] = {
				enable: v.enable ? '1' : '0', addr: v.addr, port: v.port, domain: v.domain,
				number: v.number, login: v.login, password: v.password, display: v.display
			};
		});

		var m, s, o;
		m = new form.JSONMap(data, _('Quick Setup'),
			_('This page is used to configure the basic settings of the ONT in one step. The settings are stored in the stock configuration and applied at once, as on the stock GUI; a changed serial number takes effect after a reboot. A change of the PON or WAN settings interrupts the Internet connection for a moment.'));
		this.map = m;

		/* Device role */
		s = m.section(form.NamedSection, 'role', 'role', _('Device Role'),
			_('Router: the device connects to the Internet over PON and serves the LAN (DHCP server). Mesh Node: the device is an EasyMesh agent (satellite) of another router, the EasyMesh controller. Its LAN is a DHCP client of the controller LAN, and the controller sets its SSIDs, security and channels.'));
		o = s.option(form.ListValue, 'role', _('Device role'));
		o.value('router', _('Router'));
		o.value('node', _('Mesh Node (EasyMesh agent)'));
		o.onchange = function(ev, sid, value) {
			if (!node)
				showRouterOnly(value == 'router');
		};
		if (node)
			o.description = _('After Save & Apply with Router, the page shows the PON, Internet, WiFi and VoIP settings.');

		o = s.option(form.ListValue, 'backhaul', _('Backhaul'),
			_('Radio of the WiFi backhaul to the controller. With a LAN cable to the controller the wired backhaul is used.'));
		o.value('0', _('5 GHz'));
		o.value('1', _('2.4 GHz'));
		o.depends('role', 'node');

		o = s.option(form.DummyValue, '_join', _('Join steps'));
		o.rawhtml = true;
		o.depends('role', 'node');
		o.cfgvalue = function() {
			/* Footstrap shows read-only values in its monospace font */
			return E('ol', { 'style': 'margin:0 0 0 1.5em;font-family:var(--fs-font-sans,inherit)' }, [
				E('li', {}, _('On the controller: Network > Wireless > EasyMesh, Role Controller, Apply EasyMesh. Set the channels on the controller.')),
				E('li', {}, _('On this unit: Mesh Node, Save & Apply, before it is connected to the controller LAN.')),
				E('li', {}, _('Wired backhaul: connect a LAN port of this unit to a LAN port of the controller. WiFi backhaul: press Start pairing on the controller, then the WPS button of this unit within two minutes.')),
				E('li', {}, _('The address of this unit changes: the controller shows it in its DHCP lease list (Network > LAN, DHCP lease).'))
			]).outerHTML;
		};

		if (node) {
			return m.render().then(function(n) {
				return E([], [ nc.style(), n ]);
			});
		}

		/* PON */
		s = routerOnly(m.section(form.NamedSection, 'pon', 'pon', _('PON authentication'),
			_('Most ISPs register the ONT by serial number; some also need the PLOAM password or LOID.')));
		o = s.option(form.Value, 'sn', _('GPON serial number'), _('4 vendor letters + 8 hex digits, e.g. DLKI34615A2E'));
		o.validate = function(id, v) {
			return /^[A-Za-z0-9]{4}[0-9A-Fa-f]{8}$/.test(v) ? true : _('Expected 4 characters + 8 hex digits');
		};
		o = s.option(form.Value, 'ploam', _('PLOAM password'), _('Up to 10 characters for GPON.'));
		o.password = true;
		o.datatype = 'maxlength(36)';
		o.rmempty = false;
		o = s.option(form.Value, 'loid', _('LOID'));
		o.optional = true;
		o = s.option(form.Value, 'loid_pw', _('LOID password'));
		o.password = true;
		o.optional = true;

		/* WAN */
		if (wan0) {
			s = routerOnly(m.section(form.NamedSection, 'wan', 'wan', _('Internet (PPPoE)'),
				_('Edits PON_0, the first WAN connection of the stock configuration: the Internet connection the ISP default creates. The other connections (IPTV, voice, TR-069 management, one per VLAN) are left as they are. Only the changed fields are written.')));
			o = s.option(form.DummyValue, '_wan', _('WAN connection'));
			o.cfgvalue = function() { return nc.wanLabel(wan0, 0); };
			if (wan0.ChannelMode != '2')
				o.description = _('PON_0 is not PPPoE; the PPPoE login below has no effect on it.');

			o = s.option(form.ListValue, 'isp', _('ISP preset'), _('Fills in VLAN, priority and MTU.'));
			o.value('', _('-- custom --'));
			presets.forEach(function(p) { o.value(p.id, '%s (VLAN %d)'.format(p.label, p.vid)); });
			o.onchange = L.bind(function(ev, sid, value) {
				var p = presets.filter(function(p) { return p.id == value; })[0];
				if (!p)
					return;
				this.setField('wan', 'vid', String(p.vid));
				this.setField('wan', 'prio', String(p.prio));
				this.setField('wan', 'mtu', String(p.mtu));
			}, this);

			o = s.option(form.Value, 'user', _('PPPoE username'));
			o = s.option(form.Value, 'pass', _('PPPoE password'));
			o.password = true;
			o = s.option(form.Value, 'vid', _('VLAN ID'), _('0 = untagged'));
			o.datatype = 'range(0,4094)';
			o = s.option(form.ListValue, 'prio', _('802.1p priority'), _('- = no marking'));
			nc.vprioValues(o);
			o = s.option(form.Value, 'mtu', _('MTU'));
			o.datatype = 'range(576,1500)';
			o.placeholder = '1492';
		}

		/* WiFi */
		[ 0, 1 ].forEach(function(r) {
			var w = data['wifi' + r];
			if (!w)
				return;
			s = routerOnly(m.section(form.NamedSection, 'wifi' + r, 'wifi' + r,
				_('WiFi %s').format(w.band == '5g' ? '5 GHz' : '2.4 GHz') + ' (wlan' + r + ')'));
			o = s.option(form.Value, 'ssid', _('Network name (SSID)'));
			o.datatype = 'maxlength(32)';
			o.rmempty = false;
			o = s.option(form.Value, 'key', _('WPA2/WPA3 key'));
			o.password = true;
			o.datatype = 'rangelength(8,64)';
		});

		/* VoIP */
		[ 0, 1 ].forEach(function(l) {
			if (!data['voip' + l])
				return;
			s = routerOnly(m.section(form.NamedSection, 'voip' + l, 'voip' + l, _('VoIP line %d (phone port %d)').format(l + 1, l + 1)));
			o = s.option(form.Flag, 'enable', _('Enable SIP account'));
			o = s.option(form.Value, 'addr', _('SIP server / proxy'));
			o.depends('enable', '1');
			o.datatype = 'host';
			o = s.option(form.Value, 'port', _('SIP port'));
			o.depends('enable', '1');
			o.datatype = 'port';
			o.placeholder = '5060';
			o = s.option(form.Value, 'domain', _('SIP domain'));
			o.depends('enable', '1');
			o = s.option(form.Value, 'number', _('Phone number'));
			o.depends('enable', '1');
			o = s.option(form.Value, 'login', _('Authentication user'));
			o.depends('enable', '1');
			o = s.option(form.Value, 'password', _('Authentication password'));
			o.depends('enable', '1');
			o.password = true;
			o = s.option(form.Value, 'display', _('Display name'));
			o.depends('enable', '1');
			o.optional = true;
		});

		return m.render().then(function(node) {
			return E([], [ nc.style(), node ]);
		});
	},

	setField: function(section, option, value) {
		var opt = this.map.lookupOption(option, section);
		if (opt && opt[0])
			opt[0].getUIElement(opt[1]).setValue(value);
	},

	collect: function() {
		var m = this.map, d = function(s, o) { return m.data.get('json', s, o); };
		var pon = {
			sn: d('pon', 'sn'),
			ploam: d('pon', 'ploam') || '',
			ploam_set: (d('pon', 'ploam') || '') != (this.orig.ploam || ''),
			loid: d('pon', 'loid') || '',
			loid_pw: d('pon', 'loid_pw') || '',
			loid_set: ((d('pon', 'loid') || '') != (this.orig.loid || '')) ||
			          ((d('pon', 'loid_pw') || '') != (this.orig.loid_pw || ''))
		};
		/* WAN #0: send only what differs from the stock record, so a field
		 * the user did not touch can never overwrite the stock value. */
		var base = wanFields(this.wan0 || {}),
		    wan = {};
		if (this.wan0)
			[ 'user', 'pass', 'vid', 'prio', 'mtu' ].forEach(function(k) {
				var v = d('wan', k) || ((k == 'vid' || k == 'prio') ? '0' : '');
				if (v != base[k])
					wan[k] = v;
			});
		var wifi = [], voip = [];
		[ 0, 1 ].forEach(function(r) {
			if (m.data.get('json', 'wifi' + r))
				wifi.push({ radio: r, ssid: d('wifi' + r, 'ssid') || '', key: d('wifi' + r, 'key') || '' });
			if (m.data.get('json', 'voip' + r))
				voip.push({
					line: r, enable: d('voip' + r, 'enable') == '1' ? 1 : 0,
					addr: d('voip' + r, 'addr') || '', port: d('voip' + r, 'port') || '',
					domain: d('voip' + r, 'domain') || '', number: d('voip' + r, 'number') || '',
					login: d('voip' + r, 'login') || '', password: d('voip' + r, 'password') || '',
					display: d('voip' + r, 'display') || ''
				});
		});
		return [ pon, wan, wifi, voip ];
	},

	/* Device role change: rpcd easymesh_set. Mesh Node: the agent role (the
	 * LAN becomes a DHCP client, the DHCP server stops). Router from Mesh
	 * Node: the controller role, with the backhaul radio the unit has (the
	 * LAN serves DHCP again at the router address). */
	applyRole: function(want, backhaul) {
		var cur = deviceRole(this.em), em = this.em || {}, addr = this.lanAddr;

		if (want == 'node') {
			if (cur == 'node' && backhaul == em.backhaul)
				return Promise.resolve({ ok: true, same: true });
			if (cur != 'node' &&
			    !confirm(_('The LAN of this unit becomes a DHCP client and its DHCP server stops; the address of this unit changes. Continue?')))
				return Promise.resolve(null);
			return nc.callEasymeshSet('agent', backhaul, '').then(function(res) {
				if (res && res.ok)
					ui.addNotification(null, E('p', cur == 'node' ? _('Backhaul changed; WiFi restarts.') :
						_('Device role set to Mesh Node; WiFi restarts and the LAN becomes a DHCP client. Open LuCI at the address the controller gives this unit (Network > LAN, DHCP lease on the controller).')), 'info');
				return res;
			});
		}

		if (!confirm(_('The LAN of this unit returns to the router address %s and its DHCP server starts. Disconnect it from the controller LAN first. Continue?').format(addr || '?')))
			return Promise.resolve(null);
		return nc.callEasymeshSet('controller', /^[01]$/.test(em.backhaul) ? em.backhaul : '0', '').then(function(res) {
			if (res && res.ok)
				ui.addNotification(null, E('p', _('Device role set to Router; WiFi restarts. Open LuCI at %s.').format(addr || '?')), 'info');
			return res;
		});
	},

	handleSave: function(ev) {
		var m = this.map;
		return m.save().then(L.bind(function() {
			var want = m.data.get('json', 'role', 'role'),
			    backhaul = m.data.get('json', 'role', 'backhaul') || '0';

			if (want == 'node' || deviceRole(this.em) == 'node') {
				return this.applyRole(want, backhaul).then(function(res) {
					if (res && res.error)
						throw new Error(res.error);
					if (res && res.same)
						ui.addNotification(null, E('p', _('No changes to save.')), 'info');
					return {};
				});
			}

			var a = this.collect();
			return nc.callQuickSet(a[0], a[1], a[2], a[3]).then(function(res) {
				if (res && res.error)
					throw new Error(res.error);
				ui.addNotification(null, E('p', nc.applyText(res, _('Quick Setup saved to the stock configuration.'))), 'info');
				return res;
			});
		}, this)).catch(function(e) {
			ui.addNotification(null, E('p', _('Saving failed: %s').format(e.message || e)), 'danger');
			throw e;
		});
	},

	handleSaveApply: function(ev) {
		return this.handleSave(ev).then(function(res) {
			if (res && res.reboot_required)
				nc.rebootPrompt(nc, _('The GPON serial number is read when the PON stack starts: reboot to use the new one.'));
		});
	},

	handleReset: null
});
