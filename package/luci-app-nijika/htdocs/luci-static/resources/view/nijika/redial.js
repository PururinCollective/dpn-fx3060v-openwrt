// SPDX-License-Identifier: Apache-2.0

'use strict';
'require view';
'require form';
'require uci';
'require poll';
'require ui';
'require nijika.common as nc';

/*
 * Network > PPPoE Re-dial: nijika.redial and the status of its service
 * (/usr/libexec/nijika/redial, rpcd redial_status / redial_again). PON_0
 * dials again until the PPPoE address is in one of the wanted prefixes, at
 * most max_tries times in a row.
 */

var EXAMPLE = '175.136.0.0/13';
var LOOKUP = 'https://bgp.tools/prefix-selector?ip=175.140.12.14';

/* the checks of rd_prefix (redial.sh): A.B.C.D/N, N 8-32; the host bits are
 * not used (175.140.12.14/13 is 175.136.0.0/13) */
function validPrefix(sid, v) {
	var m;
	if (v == null || v === '')
		return true;
	m = /^(0|[1-9]\d{0,2})\.(0|[1-9]\d{0,2})\.(0|[1-9]\d{0,2})\.(0|[1-9]\d{0,2})\/([89]|[12]\d|3[0-2])$/.exec(v);
	if (!m || +m[1] > 255 || +m[2] > 255 || +m[3] > 255 || +m[4] > 255)
		return _('Expected A.B.C.D/N with N 8-32, e.g. %s').format(EXAMPLE);
	return true;
}

function range(min, max) {
	return function(sid, v) {
		return /^[1-9]\d{0,2}$/.test(v) && +v >= min && +v <= max ? true : _('Expected a number from %d to %d').format(min, max);
	};
}

function stateText(st) {
	if (st.role == 'bridge')
		return _('Not used in Bridge Mode');
	if (st.role == 'mesh')
		return _('Not used in the Mesh Node role');
	if (!st.enabled)
		return _('Disabled');
	switch (st.state) {
	case 'wait': return _('Waiting for a PPPoE address');
	case 'matched': return _('The address is in %s').format(st.match);
	case 'closing': return _('Re-dial: session ended');
	case 'dialing': return _('Re-dial: dialing');
	case 'kept': return _('No wanted prefix after %d re-dials, the address stays').format(+st.tries);
	case 'noprefix': return _('No wanted prefix in the settings');
	case 'nopppoe': return _('PON_0 is not a PPPoE connection');
	default: return _('Stopped');
	}
}

return view.extend({
	load: function() {
		return Promise.all([
			L.resolveDefault(nc.callRedialStatus(), {}),
			uci.load('nijika')
		]);
	},

	render: function(data) {
		var st = data[0], m, s, o, self = this, renderContents;

		/* a restored backup of an older revision has no such section, and a
		 * section that does not exist shows no settings */
		if (!uci.get('nijika', 'redial'))
			uci.add('nijika', 'redial', 'redial');

		m = new form.Map('nijika', _('PPPoE Re-dial Configuration'),
			_('This page is used to configure the parameters for PPPoE Re-dial. The PPPoE connection PON_0 is ended and dialed again until the ISP gives an IPv4 address in one of the wanted prefixes. Each re-dial interrupts the Internet connection for some seconds. The ISP selects the address: a match is not guaranteed.'));

		s = m.section(form.NamedSection, 'redial', 'redial', _('Settings'));

		o = s.option(form.Flag, 'enabled', _('Enable'));
		o.rmempty = false;

		o = s.option(form.DynamicList, 'prefix', _('Wanted Prefixes'),
			_('One IPv4 prefix per entry (A.B.C.D/N, N 8-32). The re-dial stops when the address is in one of them. To find the prefix of an address, enter the address at %s and use the shortest prefix length of the list, for example %s for 175.140.12.14. A long prefix length needs more re-dials.')
				.format('<a href="%s" target="_blank" rel="noreferrer noopener">bgp.tools</a>'.format(LOOKUP), '<code>%s</code>'.format(EXAMPLE)));
		o.placeholder = EXAMPLE;
		o.validate = validPrefix;
		o.rmempty = false;
		o.depends('enabled', '1');
		o.retain = true;

		o = s.option(form.Value, 'max_tries', _('Maximum Re-dials'),
			_('Re-dials in a row (1-100). Then the last address stays until the PPPoE session ends. Many logins in a short time can make the ISP refuse the login for a while.'));
		o.default = '15';
		o.validate = range(1, 100);
		o.rmempty = false;
		o.depends('enabled', '1');
		o.retain = true;

		o = s.option(form.Value, 'delay', _('Re-dial Delay'),
			_('Seconds between the end of the session and the next dial (3-300).'));
		o.default = '5';
		o.validate = range(3, 300);
		o.rmempty = false;
		o.depends('enabled', '1');
		o.retain = true;

		this.statusBox = E('div', {});
		this.button = E('button', {
			'class': 'cbi-button cbi-button-action',
			'click': ui.createHandlerFn(this, 'handleAgain')
		}, _('Re-dial Again'));
		this.update(st);

		/* the status above the settings, again after each render of the map */
		renderContents = m.renderContents;
		m.renderContents = function() {
			return renderContents.apply(this, arguments).then(function(node) {
				var descr = node.querySelector('.cbi-map-descr');
				node.insertBefore(E('div', { 'class': 'cbi-section' }, [
					E('h3', {}, _('PPPoE Re-dial Status')), self.statusBox,
					E('div', { 'class': 'right' }, self.button)
				]), descr ? descr.nextSibling : node.firstChild);
				return node;
			});
		};

		return m.render().then(L.bind(function(node) {
			poll.add(L.bind(this.handleRefresh, this), 5);
			return node;
		}, this));
	},

	update: function(st) {
		var rows = [
			[ _('State'), stateText(st) ],
			[ _('PPPoE Address'), st.ip ? st.ip + (st.interface ? ' (%s)'.format(st.interface) : '') : '-' ],
			[ _('Wanted Prefixes'), (st.prefixes || []).join(', ') || _('None') ],
			[ _('Re-dials'), st.running ? _('%d of %d').format(+st.tries || 0, +st.max_tries || 0) : '-' ]
		];
		if ((st.invalid || []).length)
			rows.push([ _('Not Valid'), _('%s (not used)').format(st.invalid.join(', ')) ]);

		L.dom.content(this.statusBox, E('table', { 'class': 'table' }, rows.map(function(r) {
			return E('tr', { 'class': 'tr' }, [
				E('td', { 'class': 'td left', 'width': '33%' }, r[0]),
				E('td', { 'class': 'td left' }, r[1])
			]);
		})));
		/* a new round only when the last one is used up */
		this.button.style.display = (st.running && st.state == 'kept') ? '' : 'none';
	},

	handleRefresh: function() {
		return L.resolveDefault(nc.callRedialStatus(), null).then(L.bind(function(st) {
			if (st && !st.error)
				this.update(st);
		}, this));
	},

	handleAgain: function() {
		if (!confirm(_('The PPPoE connection is ended and dialed again until the address is in a wanted prefix. The Internet connection is interrupted. Continue?')))
			return Promise.resolve();
		return nc.callRedialAgain().then(L.bind(function(res) {
			if (res && res.error)
				throw new Error(res.error);
			return this.handleRefresh();
		}, this)).catch(function(e) {
			ui.addNotification(null, E('p', _('Re-dial failed: %s').format(e.message || e)), 'danger');
		});
	}
});
