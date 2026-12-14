// SPDX-License-Identifier: Apache-2.0

'use strict';
'require baseclass';
'require rpc';
'require nijika.common as nc';

/*
 * Status > Overview: the Fibre (GPON) card, after the status cards of Peter-Pon
 * (luci-app-gpon 15_gpon.js) and of RemixWrt (sk-g7220-openwrt 15_aero_fibre.js).
 * Left: the ONT with its fibre, the downstream light (1490 nm, continuous) and
 * the upstream laser (1310 nm, bursts), and the PON, LOS and WAN LEDs. Right:
 * ONU state with the CPU usage and clock, RX power on the class B+ window,
 * TX power, temperature of the BOSA and of the CPU, the WAN connection of the
 * default route and its traffic. Footer: release, links and details.
 *
 * On a mesh node (EasyMesh agent, nijika.common meshNode) the section is
 * the Mesh card instead: this unit with its backhaul to the controller, the
 * role, backhaul link, signal and link rate, LAN address, CPU, WiFi clients
 * and the traffic of the backhaul. A mesh node has no fibre: no PON or OMCI
 * method is called there.
 *
 * Data: rpcd nijika status, cpu_status, wan_status and mesh_status, Bridge
 * Mode (uci nijika.bridge.enabled), luci-rpc getNetworkDevices. Each card
 * is built once and updated in place: a re-inserted node restarts the
 * animation. The style sheet stays in the card: the Footstrap router keeps a
 * style sheet in #view. Motion is CSS transform and opacity only, off with
 * prefers-reduced-motion.
 */

var callBoard = rpc.declare({ object: 'system', method: 'board' });
var callRelease = rpc.declare({ object: 'nijika', method: 'release' });

/*
 * "NijikaWrt r69 (26/12/08)": revision and build date (UTC, yy/mm/dd) of
 * /etc/nijika_release. The board release of procd comes from
 * /usr/lib/os-release and names OpenWrt only.
 */
function releaseText(rel, board) {
	var d = /^\d\d(\d\d)-(\d\d)-(\d\d)/.exec(rel.build_date || '');

	if (!rel.revision)
		return String((board.release || {}).description || 'NijikaWrt').split(' / ')[0];

	return (rel.distro || 'NijikaWrt') + ' ' + rel.revision +
		(d ? ' (' + d[1] + '/' + d[2] + '/' + d[3] + ')' : '');
}

function releaseTitle(rel) {
	var t = [];

	if (rel.codename) t.push(rel.codename);
	if (rel.githash) t.push('git ' + rel.githash);
	if (rel.openwrt) t.push('OpenWrt ' + rel.openwrt);
	if (rel.build_date) t.push(_('Build Time') + ': ' + rel.build_date);
	return t.join(', ');
}

var RX_LO = -36, RX_HI = -5;		/* domain of the RX bar, dBm */
var RX_OK_LO = -27, RX_OK_HI = -8;	/* class B+ -28..-8 dBm, 1 dB margin at the low end */

var COL = { ok: '#2fbf71', warn: '#f0a020', err: '#e5484d' };
var HALO = { ok: 'rgba(47,191,113,.2)', warn: 'rgba(240,160,32,.2)', err: 'rgba(229,72,77,.2)' };

var CSS = '\
.nj-w{container-type:inline-size}\
.nj{display:grid;grid-template-columns:minmax(200px,310px) minmax(0,1fr);gap:.9em 1.8em;align-items:center}\
.nj-art{min-width:0}.nj-art svg{width:100%;height:auto;display:block;overflow:visible}\
.nj-vals{display:grid;grid-template-columns:repeat(auto-fill,minmax(min(100%,230px),1fr));gap:.85em 1.6em;min-width:0}\
.nj-v{min-width:0}\
.nj-l,.nj-s{font-size:12.5px;opacity:.72;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}\
.nj-n{display:flex;align-items:center;gap:.45em;font-size:1.3em;font-weight:650;line-height:1.3;font-variant-numeric:tabular-nums;min-width:0}\
.nj-n>span:last-child{min-width:0;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}\
.nj-v[data-row="traffic"] .nj-n>span:last-child{white-space:normal;overflow:visible}\
.nj-dot{flex:none;width:9px;height:9px;border-radius:50%;background:var(--nj-c,transparent);box-shadow:0 0 0 3px var(--nj-h,transparent)}\
.nj-dot.none{display:none}\
.nj-ds{color:#16a5c9}.nj-us{color:#e08a12}\
.nj-bar{position:relative;height:36px;margin:.2em 0 0}\
.nj-trk{position:absolute;left:0;right:0;top:9px;height:7px;border-radius:4px;overflow:hidden;background:rgba(127,127,127,.18)}\
.nj-z{position:absolute;top:0;bottom:0}\
.nj-mk{position:absolute;top:6px;width:5px;height:13px;margin-left:-2.5px;border-radius:3px;background:var(--nj-c,currentColor);box-shadow:0 0 0 2px rgba(127,127,127,.35);transition:left .6s cubic-bezier(.2,.8,.2,1)}\
.nj-mk[hidden]{display:none}\
.nj-tk{position:absolute;top:22px;font-size:10.5px;opacity:.72;transform:translateX(-50%);white-space:nowrap;font-variant-numeric:tabular-nums}\
.nj-foot{grid-column:1/-1;display:flex;flex-wrap:wrap;align-items:center;justify-content:space-between;gap:.5em 1.2em;border-top:1px solid rgba(127,127,127,.3);padding-top:.6em;font-size:12.5px}\
.nj-brand{display:inline-flex;align-items:center;gap:.5em;flex-wrap:wrap}.nj-brand b{font-weight:650}\
.nj-brand a{text-decoration:none;font-weight:600}\
.nj-sn{opacity:.72;font-variant-numeric:tabular-nums}\
.nj-det{grid-column:1/-1;font-size:12px;opacity:.72;line-height:1.5;margin-top:-.3em}\
.nj-det span+span::before{content:"\\00b7";margin:0 .55em;opacity:.7}\
@container (max-width:560px){.nj{grid-template-columns:minmax(0,1fr)}.nj-art{max-width:360px}}\
.ng-shell{fill:currentColor;fill-opacity:.07;stroke:currentColor;stroke-opacity:.38;stroke-width:1.4}\
.ng-face{fill:currentColor;fill-opacity:.05;stroke:currentColor;stroke-opacity:.2}\
.ng-port{fill:currentColor;fill-opacity:.16;stroke:currentColor;stroke-opacity:.45}\
.ng-jacket{fill:none;stroke:#e9c23a;stroke-width:5;stroke-linecap:round;stroke-opacity:.85}\
.ng-conn{fill:#2fa46a;fill-opacity:.85;stroke:#1f7a4d}\
.ng-bosa{fill:currentColor;fill-opacity:.14;stroke:currentColor;stroke-opacity:.5}\
.ng-txt{fill:currentColor;fill-opacity:.62;font:600 9px sans-serif;letter-spacing:.06em}\
.ng-brand{fill:currentColor;fill-opacity:.82;font:700 11px sans-serif;letter-spacing:.08em}\
.ng-nm{font:600 8.5px sans-serif}.ng-nm.ds{fill:#16a5c9}.ng-nm.us{fill:#e08a12}\
.ng-wifi{fill:none;stroke:currentColor;stroke-opacity:.35;stroke-width:1.6;stroke-linecap:round}\
.ng-led{fill:currentColor;fill-opacity:.18}\
.ng-led.ok{fill:#2fbf71;fill-opacity:1;filter:drop-shadow(0 0 2.5px #2fbf71)}\
.ng-led.warn{fill:#f0a020;fill-opacity:1;filter:drop-shadow(0 0 2.5px #f0a020);animation:ng-blink 1s steps(2) infinite}\
.ng-led.err{fill:#e5484d;fill-opacity:1;filter:drop-shadow(0 0 2.5px #e5484d)}\
.ng-ledl{fill:currentColor;fill-opacity:.55;font:600 6.5px sans-serif;letter-spacing:.04em}\
.ng-ds circle{fill:#22c3ee;filter:drop-shadow(0 0 3px #22c3ee)}\
.ng-us rect{fill:#f5a524;filter:drop-shadow(0 0 3px #f5a524)}\
.ng-ds .p{animation:ng-in 1.8s linear infinite;animation-delay:calc(var(--k) * -1.8s)}\
.ng-us .p{opacity:0;animation:ng-out 1.2s linear infinite;animation-delay:calc(var(--k) * -1.2s)}\
@keyframes ng-in{from{transform:translateX(0);opacity:0}12%{opacity:1}88%{opacity:1}to{transform:translateX(96px);opacity:0}}\
@keyframes ng-out{from{transform:translateX(0);opacity:0}10%{opacity:1}60%{opacity:1}70%,to{transform:translateX(-96px);opacity:0}}\
@keyframes ng-blink{to{visibility:hidden}}\
.ng-glow{fill:#22c3ee;opacity:0;transition:opacity .6s}\
.ng[data-light="1"] .ng-glow{opacity:.35;animation:ng-pulse 2.4s ease-in-out infinite}\
@keyframes ng-pulse{50%{opacity:.12}}\
.ng:not([data-light="1"]) .ng-ds,.ng:not([data-tx="1"]) .ng-us{display:none}\
.ng-ctl{fill:currentColor;fill-opacity:.05;stroke:currentColor;stroke-opacity:.3;stroke-width:1.2}\
.ng-cable{fill:none;stroke:currentColor;stroke-opacity:.18;stroke-width:3;stroke-linecap:round}\
.ng-air{fill:none;stroke:currentColor;stroke-opacity:.18;stroke-width:1.6;stroke-dasharray:2 5;stroke-linecap:round}\
.ng[data-bh="wired"] .ng-cable{stroke:#2fa46a;stroke-opacity:.85}\
.ng[data-bh="wifi"] .ng-air{stroke:#16a5c9;stroke-opacity:.8}\
.ng-bh circle{fill:#22c3ee;filter:drop-shadow(0 0 3px #22c3ee)}\
.ng-bh .p{animation:ng-bh 1.6s linear infinite;animation-delay:calc(var(--k) * -1.6s)}\
@keyframes ng-bh{from{transform:translateX(0);opacity:0}15%{opacity:1}85%{opacity:1}to{transform:translateX(52px);opacity:0}}\
.ng:not([data-bh]) .ng-bh{display:none}.ng[data-bh="wired"] .ng-bh{transform:translateY(12px)}\
@media (prefers-reduced-motion:reduce){.ng-ds .p,.ng-us .p,.ng-bh .p,.ng-led.warn,.ng[data-light="1"] .ng-glow{animation:none}.nj-mk{transition:none}}\
';

function svg(tag, attrs, children) {
	var el = document.createElementNS('http://www.w3.org/2000/svg', tag);
	for (var k in attrs)
		if (attrs[k] != null)
			el.setAttribute(k, attrs[k]);
	(children || []).forEach(function(c) {
		el.appendChild(typeof(c) == 'string' ? document.createTextNode(c) : c);
	});
	return el;
}

/* the ONT: fibre in on the left (green SC/APC), the BOSA behind the PON port,
 * LEDs on the front, WiFi above */
function drawing(model) {
	var ds = svg('g', { 'class': 'ng-ds' }), us = svg('g', { 'class': 'ng-us' }), k;

	for (k = 0; k < 4; k++)
		ds.appendChild(svg('g', { 'class': 'p', style: '--k:' + (k / 4) }, [ svg('circle', { cx: 4, cy: 74, r: 2.6 }) ]));
	for (k = 0; k < 3; k++)
		us.appendChild(svg('g', { 'class': 'p', style: '--k:' + (k / 3) }, [ svg('rect', { x: 94, y: 79.5, width: 11, height: 3.6, rx: 1.8 }) ]));

	function led(x, name) {
		return [ svg('circle', { 'class': 'ng-led', 'data-led': name, cx: x, cy: 112, r: 3.2 }),
			svg('text', { 'class': 'ng-ledl', x: x, y: 125, 'text-anchor': 'middle' }, [ name ]) ];
	}

	return svg('svg', { 'class': 'ng', viewBox: '0 0 310 140', role: 'img', 'aria-label': model }, [
		svg('path', { 'class': 'ng-jacket', d: 'M2,78 C30,78 44,78 74,78' }),
		svg('rect', { 'class': 'ng-conn', x: 74, y: 69, width: 22, height: 18, rx: 2.5 }),
		ds, us,
		svg('rect', { 'class': 'ng-shell', x: 100, y: 34, width: 204, height: 98, rx: 12 }),
		svg('rect', { 'class': 'ng-face', x: 108, y: 100, width: 188, height: 28, rx: 6 }),
		svg('rect', { 'class': 'ng-port', x: 96, y: 70, width: 8, height: 16, rx: 1.5 }),
		svg('circle', { 'class': 'ng-glow', cx: 122, cy: 78, r: 13 }),
		svg('rect', { 'class': 'ng-bosa', x: 112, y: 70, width: 20, height: 16, rx: 3 }),
		svg('text', { 'class': 'ng-nm ds', x: 138, y: 73 }, [ '1490 nm ↓' ]),
		svg('text', { 'class': 'ng-nm us', x: 138, y: 87 }, [ '1310 nm ↑' ]),
		svg('text', { 'class': 'ng-brand', x: 296, y: 58, 'text-anchor': 'end' }, [ model ]),
		svg('text', { 'class': 'ng-txt', x: 296, y: 72, 'text-anchor': 'end' }, [ 'GPON ONT' ]),
		svg('path', { 'class': 'ng-wifi', d: 'M190,24 a14,14 0 0 1 20,0 M184,18 a22,22 0 0 1 32,0 M178,12 a30,30 0 0 1 44,0' }),
		svg('circle', { cx: 200, cy: 28, r: 2.2, fill: 'currentColor', 'fill-opacity': '.4' })
	].concat(led(146, 'PON'), led(202, 'LOS'), led(258, 'WAN')));
}

/* the mesh node: the controller on the left, the backhaul (a cable or the
 * air) to this unit, LEDs on the front, WiFi above */
function meshDrawing(model) {
	var bh = svg('g', { 'class': 'ng-bh' }), k;

	for (k = 0; k < 4; k++)
		bh.appendChild(svg('g', { 'class': 'p', style: '--k:' + (k / 4) }, [ svg('circle', { cx: 44, cy: 78, r: 2.4 }) ]));

	function led(x, name) {
		return [ svg('circle', { 'class': 'ng-led', 'data-led': name, cx: x, cy: 112, r: 3.2 }),
			svg('text', { 'class': 'ng-ledl', x: x, y: 125, 'text-anchor': 'middle' }, [ name ]) ];
	}

	return svg('svg', { 'class': 'ng', viewBox: '0 0 310 140', role: 'img', 'aria-label': model }, [
		svg('rect', { 'class': 'ng-ctl', x: 2, y: 56, width: 40, height: 44, rx: 6 }),
		svg('text', { 'class': 'ng-ledl', x: 22, y: 82, 'text-anchor': 'middle' }, [ 'CTRL' ]),
		svg('path', { 'class': 'ng-cable', d: 'M42,90 L100,90' }),
		svg('path', { 'class': 'ng-air', d: 'M42,78 L100,78' }),
		bh,
		svg('rect', { 'class': 'ng-shell', x: 100, y: 34, width: 204, height: 98, rx: 12 }),
		svg('rect', { 'class': 'ng-face', x: 108, y: 100, width: 188, height: 28, rx: 6 }),
		svg('text', { 'class': 'ng-brand', x: 296, y: 58, 'text-anchor': 'end' }, [ model ]),
		svg('text', { 'class': 'ng-txt', x: 296, y: 72, 'text-anchor': 'end' }, [ 'MESH NODE' ]),
		svg('path', { 'class': 'ng-wifi', d: 'M190,24 a14,14 0 0 1 20,0 M184,18 a22,22 0 0 1 32,0 M178,12 a30,30 0 0 1 44,0' }),
		svg('circle', { cx: 200, cy: 28, r: 2.2, fill: 'currentColor', 'fill-opacity': '.4' })
	].concat(led(146, 'MESH'), led(202, 'LINK'), led(258, 'LAN')));
}

/* a value row: label, status dot, value, sub line */
function mkRow(key, label) {
	var dot = E('span', { 'class': 'nj-dot none' }), val = E('span', {}, [ '-' ]);
	var lbl = E('div', { 'class': 'nj-l' }, [ label ]), sub = E('div', { 'class': 'nj-s' }, [ ' ' ]);
	return { node: E('div', { 'class': 'nj-v', 'data-row': key }, [ lbl, E('div', { 'class': 'nj-n' }, [ dot, val ]), sub ]),
		dot: dot, val: val, lbl: lbl, sub: sub };
}

/* the title of the Overview section of a card */
function sectionTitle(el, text) {
	var sec = el.closest('.cbi-section'), h = sec && sec.querySelector('.cbi-title h3');
	if (h && h.firstChild && h.firstChild.nodeType == 3 && h.firstChild.data != text)
		h.firstChild.data = text;
}

function pos(dbm) {
	return ((Math.max(RX_LO, Math.min(RX_HI, dbm)) - RX_LO) / (RX_HI - RX_LO) * 100).toFixed(2) + '%';
}

/* ok inside [lo,hi], warn within margin of it, else err */
function level(v, lo, hi, margin) {
	return (v >= lo && v <= hi) ? 'ok' : (v >= lo - margin && v <= hi + margin) ? 'warn' : 'err';
}

function rate(bps) {
	if (bps == null || !isFinite(bps)) return '-';
	if (bps >= 1e9) return '%.2f Gbit/s'.format(bps / 1e9);
	if (bps >= 1e6) return '%.1f Mbit/s'.format(bps / 1e6);
	if (bps >= 1e3) return '%.0f kbit/s'.format(bps / 1e3);
	return '%.0f bit/s'.format(bps);
}

var card = {
	wrap: null, rows: null, art: null, prev: null, rx: null, tx: null, cpuPrev: null,

	build: function(board, rel) {
		var row = mkRow;

		function zone(a, z, c) {
			return E('span', { 'class': 'nj-z', style: 'left:%s;right:calc(100%% - %s);background:%s'.format(pos(a), pos(z), c) });
		}

		var R = this.rows = {
			state: row('state', _('ONU state')),
			rx: row('rx', _('RX power')),
			tx: row('tx', _('TX power')),
			temp: row('temp', _('Temperature')),
			wan: row('wan', _('WAN')),
			traffic: row('traffic', _('Traffic'))
		};

		/* the class B+ window as zones, the reading as a marker */
		this.mk = E('span', { 'class': 'nj-mk', hidden: 'hidden' });
		R.rx.sub.replaceWith(E('div', { 'class': 'nj-bar', title: _('ITU-T G.984 class B+: the receiver operates from -28 to -8 dBm.') }, [
			E('div', { 'class': 'nj-trk' }, [
				zone(RX_LO, -28, 'rgba(229,72,77,.45)'), zone(-28, RX_OK_LO, 'rgba(240,160,32,.45)'),
				zone(RX_OK_LO, RX_OK_HI, 'rgba(47,191,113,.42)'), zone(RX_OK_HI, RX_HI, 'rgba(229,72,77,.45)') ]),
			this.mk,
			E('span', { 'class': 'nj-tk', style: 'left:' + pos(-28) }, [ '-28' ]),
			E('span', { 'class': 'nj-tk', style: 'left:' + pos(-8) }, [ '-8 dBm' ])
		]));
		R.traffic.node.setAttribute('title', _('Counters of the Linux interface. Flows offloaded to the hardware NAT may not be counted.'));

		this.art = drawing(String(board.model || 'NijikaWrt').replace(/^D-Link\s+/, ''));
		this.sn = E('span', { 'class': 'nj-sn' });
		this.det = E('div', { 'class': 'nj-det' });
		this.wrap = E('div', { 'class': 'nj-w' }, [ E('style', {}, CSS), nc.style(), E('div', { 'class': 'nj' }, [
			E('div', { 'class': 'nj-art' }, [ this.art ]),
			E('div', { 'class': 'nj-vals' }, [ R.state.node, R.rx.node, R.tx.node, R.temp.node, R.wan.node, R.traffic.node ]),
			E('div', { 'class': 'nj-foot' }, [
				E('span', { 'class': 'nj-brand' }, [
					E('b', { title: releaseTitle(rel) }, [ releaseText(rel, board) ]), '·',
					E('a', { href: L.url('admin/nijika/status') }, [ _('ONT Status') + ' ›' ]), '·',
					E('a', { href: L.url('admin/nijika/provision') }, [ _('OLT Provision') + ' ›' ]), '·',
					E('a', { href: L.url('admin/network/ponwan') }, [ _('PON WAN') + ' ›' ]) ]),
				this.sn ]),
			this.det ]) ]);
	},

	led: function(name, cls) {
		var n = this.art.querySelector('[data-led="' + name + '"]');
		if (n)
			n.setAttribute('class', 'ng-led' + (cls ? ' ' + cls : ''));
	},

	put: function(r, lvl, text, sub) {
		r.dot.className = 'nj-dot' + (lvl ? '' : ' none');
		r.dot.style.setProperty('--nj-c', lvl ? COL[lvl] : 'transparent');
		r.dot.style.setProperty('--nj-h', lvl ? HALO[lvl] : 'transparent');
		r.val.replaceChildren(text);
		if (sub !== undefined)
			r.sub.textContent = sub || ' ';
	},

	/* the rate between two readings of the byte counters of one interface */
	rates: function(ifname, dev) {
		var stats = (dev && dev.stats) || {};
		var rxb = Number(stats.rx_bytes), txb = Number(stats.tx_bytes), t = Date.now() / 1000, p = this.prev;

		if (!isFinite(rxb) || !isFinite(txb) || !ifname) {
			this.prev = this.rx = this.tx = null;
			return;
		}
		if (p && p.ifname == ifname && t > p.t && rxb >= p.rx && txb >= p.tx) {
			this.rx = (rxb - p.rx) * 8 / (t - p.t);
			this.tx = (txb - p.tx) * 8 / (t - p.t);
		}
		else if (!p || p.ifname != ifname) {
			this.rx = this.tx = null;
		}
		this.prev = { ifname: ifname, t: t, rx: rxb, tx: txb };
	},

	/* CPU usage in percent: the change of the busy jiffies over the change of
	 * all jiffies between two readings of /proc/stat (cpu_status stat) */
	usage: function(stat) {
		var p = this.cpuPrev, busy = stat ? Number(stat[0]) : NaN, total = stat ? Number(stat[1]) : NaN, pc = null;

		if (!isFinite(busy) || !isFinite(total)) {
			this.cpuPrev = null;
			return null;
		}
		if (p && total > p.total && busy >= p.busy)
			pc = Math.min(100, (busy - p.busy) * 100 / (total - p.total));
		this.cpuPrev = { busy: busy, total: total };
		return pc;
	},

	update: function(st, wans, devs, cpu, bridge) {
		var R = this.rows, self = this;
		var los = !!st.los, rx = parseFloat(st.rx_dbm), tx = parseFloat(st.tx_dbm), temp = parseFloat(st.temp_c);
		var o5 = /^O5/.test(st.state || ''), key = (st.state || '').substr(0, 2);
		var hasRx = !los && !isNaN(rx), hasTx = !isNaN(tx);

		/* ONU state, with the CPU usage of all cores since the last refresh
		 * and the CPU clock */
		var pc = this.usage(cpu.stat), mhz = +cpu.cur;
		this.put(R.state, los ? 'err' : (o5 ? 'ok' : (/^O7/.test(st.state || '') || !st.state ? 'err' : 'warn')),
			(los ? _('Loss of signal') : (st.state || _('unknown'))) + (pc == null ? '' : ' / %.0f%%'.format(pc)),
			mhz > 0 ? _('CPU %d MHz').format(mhz) : (los ? (st.state || '') : (nc.STATE_TEXT[key] || '')));
		R.state.node.setAttribute('title', [ los ? st.state : nc.STATE_TEXT[key],
			pc == null ? null : _('CPU usage %.0f%%').format(pc), mhz > 0 ? _('CPU clock %d MHz').format(mhz) : null
		].filter(function(t) { return t; }).join(', '));

		/* RX power */
		var rl = hasRx ? level(rx, RX_OK_LO, RX_OK_HI, 1) : 'err';
		this.put(R.rx, rl, hasRx ? '%.1f dBm'.format(rx) : _('no light'));
		if (hasRx) {
			this.mk.removeAttribute('hidden');
			this.mk.style.left = pos(rx);
			this.mk.style.setProperty('--nj-c', COL[rl]);
		}
		else {
			this.mk.setAttribute('hidden', 'hidden');
		}

		/* TX power */
		this.put(R.tx, hasTx ? level(tx, 0.5, 5, 1) : null, hasTx ? '%.1f dBm'.format(tx) : _('off'),
			hasTx ? '1310 nm' + (st.bias_ma ? ', %s mA'.format(st.bias_ma) : '') : '');

		/* temperature of the BOSA and of the CPU (thermal zone 0, no trip
		 * points); the dot shows the worse of the two */
		var ct = parseFloat(cpu.temp), LV = [ null, 'ok', 'warn', 'err' ];
		var tl = isNaN(temp) ? 0 : (temp > 85 ? 3 : (temp > 70 ? 2 : 1));
		var cl = isNaN(ct) ? 0 : (ct > 100 ? 3 : (ct > 85 ? 2 : 1));
		this.put(R.temp, LV[Math.max(tl, cl)],
			(isNaN(temp) ? '-' : '%.1f °C'.format(temp)) + (isNaN(ct) ? '' : ' / %.1f °C'.format(ct)),
			isNaN(ct) ? _('BOSA') : _('BOSA / CPU'));

		/* the WAN connection of the default route; in Bridge Mode PON_0,
		 * bridged to LAN1 */
		var w = bridge ? wans.filter(function(x) { return x.index == 0; })[0] : nc.wanDefault(wans);
		if (bridge)
			this.put(R.wan, w && w.state == 'up' ? 'ok' : 'err', _('Bridge Mode'),
				w ? _('PON_0 to LAN1%s').format(+w.vid ? ', VLAN ' + w.vid : '') : _('No WAN connection PON_0.'));
		else if (w)
			this.put(R.wan, 'ok', w.ip4 || w.ip6, '%s%s'.format(nc.wanMode(w), w.vid ? ', VLAN ' + w.vid : ''));
		else
			this.put(R.wan, wans.length ? 'err' : null, _('No connection'), wans.length ? '' : _('No WAN connection in the stock configuration.'));

		/* traffic of that connection */
		var ifname = w ? w.ifname : null;
		this.rates(ifname, ifname ? devs[ifname] : null);
		this.put(R.traffic, null, E('span', {}, [ E('span', { 'class': 'nj-ds' }, [ '↓ ' ]), rate(this.rx), '  ',
			E('span', { 'class': 'nj-us' }, [ '↑ ' ]), rate(this.tx) ]),
			ifname ? _('%s interface counters').format(ifname) : '');

		/* the drawing */
		this.art.setAttribute('data-light', hasRx ? '1' : '0');
		this.art.setAttribute('data-tx', (hasRx && hasTx) ? '1' : '0');
		this.led('PON', los ? null : (o5 ? 'ok' : 'warn'));
		this.led('LOS', los ? 'err' : null);
		this.led('WAN', w && (!bridge || w.state == 'up') ? 'ok' : null);

		/* footer and details */
		this.sn.textContent = st.sn ? _('GPON SN %s').format(st.sn) : '';
		var details = [];
		/* vendor id of ME 131; some OLTs (and OLT sticks) send none */
		if (/[A-Za-z0-9]{2}/.test(st.olt_vendor || ''))
			details.push(_('OLT vendor %s').format(st.olt_vendor));
		if (st.voltage_v)
			details.push(_('Supply %s V').format(st.voltage_v));
		(st.alarms || []).forEach(function(a) {
			if (a.status == 'yes')
				details.push(_('Alarm: %s').format(a.name));
		});
		this.det.replaceChildren.apply(this.det, details.map(function(t) { return E('span', {}, [ t ]); }));
	}
};

/* WiFi signal of the backhaul station, dBm */
function signalLevel(dbm) {
	return dbm >= -67 ? 'ok' : (dbm >= -75 ? 'warn' : 'err');
}

function band(freq) {
	var f = +freq;
	return f >= 5925 ? '6 GHz' : (f >= 5000 ? '5 GHz' : (f > 0 ? '2.4 GHz' : ''));
}

/* the Mesh card of a mesh node (EasyMesh agent) */
var mesh = {
	wrap: null, rows: null, art: null, prev: null, rx: null, tx: null, cpuPrev: null,

	put: card.put,
	rates: card.rates,
	usage: card.usage,

	build: function(board, rel) {
		var R = this.rows = {
			role: mkRow('role', _('EasyMesh role')),
			backhaul: mkRow('backhaul', _('Backhaul')),
			signal: mkRow('signal', _('Signal')),
			rate: mkRow('rate', _('Link rate')),
			lan: mkRow('lan', _('LAN')),
			cpu: mkRow('cpu', _('CPU')),
			clients: mkRow('clients', _('WiFi clients')),
			traffic: mkRow('traffic', _('Traffic'))
		};

		R.traffic.node.setAttribute('title', _('Counters of the Linux interface of the backhaul.'));
		this.art = meshDrawing(String(board.model || 'NijikaWrt').replace(/^D-Link\s+/, ''));
		this.name = E('span', { 'class': 'nj-sn' });
		this.det = E('div', { 'class': 'nj-det' });
		this.wrap = E('div', { 'class': 'nj-w' }, [ E('style', {}, CSS), nc.style(), E('div', { 'class': 'nj' }, [
			E('div', { 'class': 'nj-art' }, [ this.art ]),
			E('div', { 'class': 'nj-vals' }, Object.keys(R).map(function(k) { return R[k].node; })),
			E('div', { 'class': 'nj-foot' }, [
				E('span', { 'class': 'nj-brand' }, [
					E('b', { title: releaseTitle(rel) }, [ releaseText(rel, board) ]), '·',
					E('a', { href: L.url('admin/network/wlan') }, [ _('Wireless') + ' ›' ]), '·',
					E('a', { href: L.url('admin/network/lan') }, [ _('LAN') + ' ›' ]) ]),
				this.name ]),
			this.det ]) ]);
	},

	led: card.led,

	update: function(m, devs, cpu) {
		var R = this.rows, lan = m.lan || {}, link = m.link || null, running = L.toArray(m.running);
		var agent = running.indexOf('map_agent') >= 0, wired = !link && !!lan.gw4;
		var sig = link ? parseFloat(link.signal) : NaN;

		/* role: the stock map_agent runs it */
		this.put(R.role, agent ? 'ok' : 'err', m.role == 'auto' ? _('Agent (auto)') : _('Agent'),
			agent ? _('map_agent running') : _('map_agent not running'));

		/* backhaul: the WiFi station connected to the backhaul BSS of the
		 * controller, else the LAN port when the LAN has an address of the
		 * controller's DHCP server */
		if (link)
			this.put(R.backhaul, 'ok', _('WiFi %s').format(band(link.freq)).trim(), link.ssid || link.bssid || '');
		else if (wired)
			this.put(R.backhaul, 'ok', _('Ethernet'), _('LAN port'));
		else
			this.put(R.backhaul, 'err', _('Not connected'), m.backhaul == '1' ? _('WiFi 2.4 GHz configured') :
				(m.backhaul == '3' ? _('WiFi auto configured') : _('WiFi 5 GHz configured')));

		this.put(R.signal, isNaN(sig) ? null : signalLevel(sig), isNaN(sig) ? '-' : '%d dBm'.format(sig),
			link ? [ link.bssid, link.freq ? link.freq + ' MHz' : null ].filter(function(t) { return t; }).join(', ') : '');

		this.put(R.rate, null, link && (link.tx_rate || link.rx_rate) ?
			E('span', {}, [ E('span', { 'class': 'nj-us' }, [ '↑ ' ]), link.tx_rate || '-', '  ',
				E('span', { 'class': 'nj-ds' }, [ '↓ ' ]), link.rx_rate || '-' ]) : '-',
			link && (link.tx_rate || link.rx_rate) ? _('Mbit/s, %s').format(link.ifname) : '');

		/* the LAN: a DHCP client of the controller */
		this.put(R.lan, lan.ip4 ? 'ok' : 'err', lan.ip4 ? (lan.prefix4 ? '%s/%s'.format(lan.ip4, lan.prefix4) : lan.ip4) : _('No address'),
			lan.gw4 ? _('Controller %s').format(lan.gw4) : (lan.dhcp ? _('DHCP client') : ''));

		/* CPU usage since the last refresh, temperature and clock */
		var pc = this.usage(cpu.stat), mhz = +cpu.cur, ct = parseFloat(cpu.temp);
		this.put(R.cpu, isNaN(ct) ? null : (ct > 100 ? 'err' : (ct > 85 ? 'warn' : 'ok')),
			(pc == null ? '-' : '%.0f%%'.format(pc)) + (isNaN(ct) ? '' : ' / %.1f °C'.format(ct)),
			mhz > 0 ? _('CPU %d MHz').format(mhz) : '');

		this.put(R.clients, null, String(m.clients != null ? m.clients : '-'), _('stations on the access points'));

		/* traffic of the backhaul interface, else of the LAN bridge */
		var ifname = link ? link.ifname : (lan.ifname || 'br0');
		this.rates(ifname, devs[ifname]);
		this.put(R.traffic, null, E('span', {}, [ E('span', { 'class': 'nj-ds' }, [ '↓ ' ]), rate(this.rx), '  ',
			E('span', { 'class': 'nj-us' }, [ '↑ ' ]), rate(this.tx) ]),
			_('%s interface counters').format(ifname));

		/* the drawing */
		if (link || wired)
			this.art.setAttribute('data-bh', link ? 'wifi' : 'wired');
		else
			this.art.removeAttribute('data-bh');
		this.led('MESH', agent ? 'ok' : 'err');
		this.led('LINK', (link || wired) ? 'ok' : 'warn');
		this.led('LAN', lan.ip4 ? 'ok' : null);

		this.name.textContent = m.name ? _('Device name %s').format(m.name) : '';
		this.det.replaceChildren.apply(this.det, running.map(function(d) { return E('span', {}, [ d ]); }));
	}
};

var boardP = null, relP = null;

return baseclass.extend({
	title: _('Fibre (GPON)'),

	load: function() {
		if (!boardP) {
			boardP = L.resolveDefault(callBoard(), {});
			relP = L.resolveDefault(callRelease(), {});
		}

		return nc.meshNode().then(function(mn) {
			/* a mesh node: no PON, no OMCI, no WAN */
			if (mn.node)
				return Promise.all([ mn, null, null, nc.netDevices(), boardP, relP, L.resolveDefault(nc.callCpuStatus(), {}) ]);

			return Promise.all([
				mn,
				L.resolveDefault(nc.callStatus(), {}),
				nc.wanStatus(),
				nc.netDevices(),
				boardP,
				relP,
				L.resolveDefault(nc.callCpuStatus(), {}),
				nc.bridgeMode()
			]);
		});
	},

	render: function(data) {
		var mn = data[0] || {}, active, title;

		if (mn.node) {
			if (!mesh.wrap)
				mesh.build(data[4] || {}, data[5] || {});
			mesh.update(mn.mesh || {}, data[3] || {}, data[6] || {});
			active = mesh;
			title = _('Mesh (EasyMesh)');
		}
		else {
			var st = data[1] || {};
			if (st.error)
				return E('em', {}, st.error);

			if (!card.wrap)
				card.build(data[4] || {}, data[5] || {});
			card.update(st, data[2] || [], data[3] || {}, data[6] || {}, !!data[7]);
			active = card;
			title = _('Fibre (GPON)');
		}

		/* the section title follows the card, once the card is in the page */
		Promise.resolve().then(function() { sectionTitle(active.wrap, title); });

		/* the same node every poll, inserted only when not in the page yet */
		return active.wrap.isConnected ? null : active.wrap;
	}
});
