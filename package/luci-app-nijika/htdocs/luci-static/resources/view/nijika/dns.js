// SPDX-License-Identifier: Apache-2.0

'use strict';
'require view';
'require form';
'require uci';
'require nijika.common as nc';

/*
 * Services > Secure DNS: dnsproxy (AdGuard) as the DNS server of the LAN and
 * the router (nijika.doh, /etc/init.d/nijika-doh,
 * /usr/libexec/nijika/dnsproxy-run). Several upstreams of any kind dnsproxy
 * takes (DNS over HTTPS, TLS, QUIC, HTTP/3, DNS stamps, plain DNS), asked in
 * parallel by default. The stock dnsmasq keeps the ISP's own domains and
 * private reverse lookups on 127.0.0.1:<stock_port>.
 */

var DEF_UPSTREAM = 'https://b.hitoha.moe/dns-query';
var UPSTREAM_RE = /^(https|tls|quic|h3|sdns|tcp|udp):\/\/\S+$|^(\[\/[^\s\]]*\/\])?(\[[0-9A-Fa-f:.]+\]|[0-9A-Za-z.:_-]+)(:\d+)?$/;

function validUpstream(id, v) {
	if (v == null || v === '')
		return true;
	if (/^-/.test(v) || /[\s;'"`$\\]/.test(v) || !UPSTREAM_RE.test(v))
		return _('Expected https://host/path, tls://host, quic://host, h3://host/path, sdns://stamp or an IP address');
	return true;
}

return view.extend({
	load: function() {
		return uci.load('nijika');
	},

	render: function() {
		var m, s, o;

		/* one resolver (resolver_url, before the upstream list): show it as
		 * the first upstream, saved as the list */
		var old = uci.get('nijika', 'doh', 'resolver_url');
		if (old && !uci.get('nijika', 'doh', 'upstream')) {
			uci.set('nijika', 'doh', 'upstream', [ old ]);
			uci.unset('nijika', 'doh', 'resolver_url');
		}

		m = new form.Map('nijika', _('Secure DNS Configuration'),
			_('This page is used to configure the DNS proxy (dnsproxy), the DNS server on port 53 for the LAN and the router. Lookups go to the upstream resolvers below over an encrypted connection: DNS over HTTPS, DNS over TLS or DNS over QUIC. The stock DNS server (dnsmasq) moves to 127.0.0.1 and answers only the ISP\'s own domains (voice/IMS, TR-069 management) and reverse lookups of private addresses with the ISP\'s DNS, so phone and remote management keep working.'));

		s = m.section(form.NamedSection, 'doh', 'doh');
		s.tab('general', _('General Settings'));
		s.tab('cache', _('Cache'));
		s.tab('advanced', _('Advanced Settings'));

		o = s.taboption('general', form.Flag, 'enabled', _('Enable'),
			_('Off: the stock dnsmasq serves port 53 again and asks the ISP\'s DNS.'));
		o.default = '1';
		o.rmempty = false;

		o = s.taboption('general', form.DynamicList, 'upstream', _('Upstream Resolvers'),
			_('One resolver per entry: <code>https://host/dns-query</code> (DNS over HTTPS), <code>tls://host</code> (DNS over TLS), <code>quic://host</code> (DNS over QUIC), <code>h3://host/dns-query</code> (DNS over HTTPS with HTTP/3), <code>sdns://...</code> (DNS stamp) or an IP address (plain DNS, not encrypted). <code>[/example.com/]address</code> sends only that domain to the address.'));
		o.placeholder = DEF_UPSTREAM;
		o.default = [ DEF_UPSTREAM ];
		o.validate = validUpstream;
		o.rmempty = false;
		o.depends('enabled', '1');

		o = s.taboption('general', form.ListValue, 'upstream_mode', _('Upstream Mode'),
			_('Parallel: every upstream at once, the first answer is used. Load balance: one upstream per lookup, the faster ones more often. Fastest address: every upstream, the address that answers fastest is used.'));
		o.value('parallel', _('Parallel (default)'));
		o.value('load_balance', _('Load balance'));
		o.value('fastest_addr', _('Fastest address'));
		o.default = 'parallel';
		o.depends('enabled', '1');

		o = s.taboption('general', form.DynamicList, 'fallback', _('Fallback Resolvers'),
			_('Asked only when every upstream resolver fails. Same formats as above. Empty: none.'));
		o.placeholder = 'tls://1.1.1.1';
		o.validate = validUpstream;
		o.depends('enabled', '1');

		o = s.taboption('general', form.Value, 'bootstrap_dns', _('Bootstrap DNS'),
			_('Plain DNS servers, comma separated, used only to look up the host names of the resolvers.'));
		o.placeholder = '1.1.1.1,8.8.8.8';
		o.default = '1.1.1.1,8.8.8.8';
		o.validate = function(id, v) {
			if (v == null || v === '')
				return true;
			return /^[0-9A-Fa-f:.\[\]]+(,[0-9A-Fa-f:.\[\]]+)*$/.test(v.replace(/\s+/g, '')) ? true : _('Expected IP addresses, comma separated');
		};
		o.depends('enabled', '1');

		o = s.taboption('cache', form.Flag, 'cache', _('Enable Cache'));
		o.default = '1';
		o.rmempty = false;
		o.depends('enabled', '1');

		o = s.taboption('cache', form.Value, 'cache_size', _('Cache Size (bytes)'));
		o.datatype = 'uinteger';
		o.placeholder = '1048576';
		o.default = '1048576';
		o.depends('cache', '1');

		o = s.taboption('cache', form.Flag, 'cache_optimistic', _('Optimistic Cache'),
			_('Expired entries are answered at once (TTL 60 s) and refreshed in the background.'));
		o.default = '0';
		o.depends('cache', '1');

		o = s.taboption('cache', form.Value, 'cache_min_ttl', _('Minimum TTL (s)'),
			_('Cached entries are kept at least this long. 0: as the resolver answers.'));
		o.datatype = 'uinteger';
		o.placeholder = '0';
		o.depends('cache', '1');

		o = s.taboption('cache', form.Value, 'cache_max_ttl', _('Maximum TTL (s)'),
			_('Cached entries are kept at most this long. 0: as the resolver answers.'));
		o.datatype = 'uinteger';
		o.placeholder = '0';
		o.depends('cache', '1');

		o = s.taboption('advanced', form.Flag, 'http3', _('HTTP/3'),
			_('Use HTTP/3 for <code>https://</code> resolvers that offer it.'));
		o.default = '0';
		o.depends('enabled', '1');

		o = s.taboption('advanced', form.Value, 'timeout', _('Upstream Timeout (s)'));
		o.datatype = 'range(1,60)';
		o.placeholder = '10';
		o.depends('enabled', '1');

		o = s.taboption('advanced', form.Flag, 'ipv6_disabled', _('Disable IPv6 Answers'),
			_('AAAA lookups are answered with no address. For networks without IPv6.'));
		o.default = '0';
		o.depends('enabled', '1');

		o = s.taboption('advanced', form.Flag, 'refuse_any', _('Refuse ANY Lookups'));
		o.default = '0';
		o.depends('enabled', '1');

		o = s.taboption('advanced', form.Value, 'stock_port', _('Stock DNS Port'),
			_('Port of the stock dnsmasq on 127.0.0.1 while the DNS proxy serves port 53.'));
		o.datatype = 'port';
		o.placeholder = '5054';
		o.depends('enabled', '1');

		return m.render().then(function(node) {
			if (uci.get('nijika', 'bridge', 'enabled') == '1')
				nc.mapNotice(node, nc.bridgeNotice(_('In Bridge Mode this device has no Internet connection: the DNS proxy does not run, and the router on LAN1 resolves names for its own LAN.')));
			else if (uci.get('nijika', 'halfbridge', 'enabled') == '1')
				nc.mapNotice(node, nc.halfBridgeNotice(_('In PPPoE Half-Bridge this device has no IPv4 Internet connection: the DNS proxy does not run. The routers on LAN1 receive the DNS servers of the PPPoE connection by DHCP.')));
			return node;
		});
	}
});
