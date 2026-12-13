// SPDX-License-Identifier: Apache-2.0

'use strict';
'require baseclass';
'require nijika.common as nc';

/*
 * Status > Overview, ONT: the ONT and the OLT as OMCI shows them (ME 256
 * ONT-G, ME 131 OLT-G), and the VLANs the OLT provisioned with the UNI they
 * apply to (ME 171 extended VLAN tagging operation: PPTP Ethernet UNI, VEIP).
 * The VLAN section is after the overview of RemixWrt (zc-512-openwrt).
 *
 * Data: rpcd nijika olt (four omcicli queries), read every OLT_TTL ms and not
 * on every poll; wan_status for the WAN connection of a VLAN.
 *
 * Layout: with Footstrap the card is moved into the System / Memory / Storage
 * grid of the theme, under System. Cards of one grid row have the same
 * height. Other themes show it after System (include order).
 */

var OLT_TTL = 30000;

var CSS = '\
.fs-ovl.nj-ovl>.fs-ovl-sys{grid-row:1}\
.fs-ovl.nj-ovl>.fs-ovl-mem{grid-row:1}\
.fs-ovl.nj-ovl>.fs-ovl-sto{grid-row:2}\
.fs-ovl.nj-ovl>.nj-ovl-ont{grid-column:1;grid-row:2;margin:0;min-width:0}\
@container fs-view (max-width:50rem){\
.fs-ovl.nj-ovl>.fs-ovl-sys,.fs-ovl.nj-ovl>.fs-ovl-mem,.fs-ovl.nj-ovl>.fs-ovl-sto,\
.fs-ovl.nj-ovl>.nj-ovl-ont{grid-column:1;grid-row:auto}}\
.nj-o{display:grid;grid-template-columns:repeat(auto-fit,minmax(min(100%,200px),1fr));gap:.9em 1.6em}\
.nj-o h4,.nj-vh h4{margin:0 0 .4em;font-size:12.5px;font-weight:650;opacity:.72}\
.nj-kv{display:grid;grid-template-columns:auto minmax(0,1fr);gap:.3em 1em;font-size:13px}\
.nj-kv>span:nth-child(odd){opacity:.72;white-space:nowrap}\
.nj-kv>span:nth-child(even){min-width:0;overflow:hidden;text-overflow:ellipsis;white-space:nowrap;font-variant-numeric:tabular-nums}\
.nj-vh{display:flex;flex-wrap:wrap;align-items:baseline;justify-content:space-between;gap:.2em 1em;margin-top:1.1em}\
.nj-vh small{font-size:12px;opacity:.72}\
.nj-vl{display:grid;grid-template-columns:repeat(auto-fill,minmax(150px,1fr));gap:.6em}\
.nj-vt{display:flex;align-items:center;justify-content:space-between;gap:.5em;padding:.55em .8em;border:1px solid rgba(127,127,127,.3);border-radius:8px;background:rgba(127,127,127,.06);min-width:0}\
.nj-vid{font-size:1.25em;font-weight:650;font-variant-numeric:tabular-nums}\
.nj-vb{display:flex;flex-wrap:wrap;justify-content:flex-end;gap:.3em}\
.nj-bd{font-size:10.5px;font-weight:700;letter-spacing:.04em;padding:.12em .65em;border-radius:1em;border:1px solid currentColor;white-space:nowrap}\
.nj-bd.pptp{color:#4f8cf7;background:rgba(79,140,247,.14)}\
.nj-bd.veip{color:#2fbf71;background:rgba(47,191,113,.14)}\
.nj-bd.other{color:inherit;opacity:.75;background:rgba(127,127,127,.12)}\
.nj-oe{font-size:13px;opacity:.72}\
';

/* attribute of the first instance of an ME, decoded to text when it is text */
function meText(me, key) {
	var inst = ((me || {}).instances || [])[0], v;
	if (!inst)
		return null;
	v = nc.attr(inst, key);
	if (v == null || /^(0x)?0*$/i.test(String(v).trim()))
		return null;
	return nc.hexToAscii(v) || String(v).trim();
}

/* the badge of a UNI: G.988 9.3.13 association type 2 is a PPTP Ethernet
 * UNI, 10 the VEIP (the router side) */
function side(type, point) {
	var t = nc.toInt(type), mp = nc.toInt(point), hex = isNaN(mp) ? '' : '0x%04x'.format(mp);

	if (t == 10 || nc.uniLabel(type, point) == 'VEIP')
		return { key: 'veip', text: 'VEIP', title: _('VEIP %s (router)').format(hex) };
	if (t == 2)
		return { key: 'pptp', text: 'PPTP', title: _('PPTP Ethernet UNI %s (%s)').format(hex, nc.uniLabel(type, point)) };
	return { key: 'other', text: nc.ASSOC_TYPES[t] || '?', title: '%s %s'.format(nc.ASSOC_TYPES[t] || _('Association type %s').format(type), hex) };
}

/* a tag filter that names one VLAN: priority 15 is "no tag", 14 the default
 * rule, VID 4096 any VID */
function filterVid(f) {
	var v = f ? +f.vid : NaN;
	return (f && f.pri != '15' && f.pri != '14' && v >= 0 && v < 4096) ? v : null;
}

/* { vid: { sides: { key: side } } } from the ME 171 rules; a rule that
 * removes 3 tags drops the frame */
function vlans(olt) {
	var out = {};

	((olt.me171 || {}).instances || []).forEach(function(inst) {
		var s = side(nc.attr(inst, 'AssociationType'), nc.attr(inst, 'AssociatedMePoint'));

		nc.extVlanRules(inst).forEach(function(r) {
			var vid;
			if (r.treatmentOuter && r.treatmentOuter.rm == '3')
				return;
			vid = filterVid(r.filterOuter);
			if (vid == null)
				vid = filterVid(r.filterInner);
			if (vid == null)
				return;
			out[vid] = out[vid] || { sides: {} };
			out[vid].sides[s.key] = s;
		});
	});

	/* no ME 171 rule: the VLANs of the tagging filters, without a UNI */
	if (!Object.keys(out).length)
		((olt.me84 || {}).instances || []).forEach(function(inst) {
			nc.vtfdVids(inst).forEach(function(vid) {
				if (vid > 0 && vid < 4096)
					out[vid] = out[vid] || { sides: {} };
			});
		});

	return out;
}

function kv(rows) {
	var out = [];
	rows.forEach(function(r) {
		out.push(E('span', {}, r[0]), E('span', { 'title': r[2] || r[1] || null }, r[1] || '-'));
	});
	return E('div', { 'class': 'nj-kv' }, out);
}

var card = {
	root: null, olt: null, at: 0, tries: 0,

	load: function() {
		var self = this, now = Date.now();

		if (!this.olt || now - this.at > OLT_TTL) {
			this.at = now;
			this.olt = L.resolveDefault(nc.callOlt(), {}).then(function(r) {
				/* read again on the next poll after an error */
				if (!r || r.error)
					self.at = 0;
				return r || {};
			});
		}
		return Promise.all([ this.olt, nc.wanStatus() ]);
	},

	update: function(olt, wans) {
		if (!this.root)
			this.root = E('div', {});

		if (olt.error) {
			this.root.replaceChildren(E('style', {}, CSS), E('em', {}, olt.error));
			return;
		}

		var g131 = ((olt.me131 || {}).instances || [])[0], vendorHex = g131 ? nc.attr(g131, 'OltVendorId') : null;
		var list = vlans(olt), vids = Object.keys(list).map(Number).sort(function(a, b) { return a - b; });

		var tiles = vids.map(function(vid) {
			var sides = list[vid].sides;
			var wan = L.toArray(wans).filter(function(w) { return +w.vid == vid; }).map(function(w) {
				return '%s: %s, %s'.format(w.name, nc.wanService(w), nc.wanMode(w));
			});
			return E('div', { 'class': 'nj-vt', 'title': wan.length ? wan.join('\n') : _('No WAN connection on this VLAN') }, [
				E('span', { 'class': 'nj-vid' }, String(vid)),
				E('span', { 'class': 'nj-vb' }, [ 'pptp', 'veip', 'other' ].filter(function(k) { return sides[k]; }).map(function(k) {
					return E('span', { 'class': 'nj-bd ' + k, 'title': sides[k].title }, sides[k].text);
				}))
			]);
		});

		this.root.replaceChildren(
			E('style', {}, CSS),
			E('div', { 'class': 'nj-o' }, [
				E('div', {}, [ E('h4', {}, _('Device')), kv([
					[ _('Vendor ID'), meText(olt.me256, 'VID') ],
					[ _('Version'), meText(olt.me256, 'Version') ],
					[ _('Serial Number'), meText(olt.me256, 'SerialNum') ]
				]) ]),
				E('div', {}, [ E('h4', {}, _('OLT')), kv([
					[ _('OLT Vendor ID'), meText(olt.me131, 'OltVendorId'), vendorHex ],
					[ _('Equipment ID'), meText(olt.me131, 'EquipId') ],
					[ _('Version'), meText(olt.me131, 'Version') ]
				]) ])
			]),
			E('div', { 'class': 'nj-vh' }, [
				E('h4', {}, _('VLAN')),
				E('small', {}, _('VLAN ID and UNI, as provisioned by the OLT (ME 171)'))
			]),
			tiles.length ? E('div', { 'class': 'nj-vl' }, tiles) :
				E('div', { 'class': 'nj-oe' }, _('No VLAN provisioned by the OLT.'))
		);
	},

	/* into the Footstrap grid, under System; the grid appears once the
	 * stock System, Memory and Storage sections are drawn */
	place: function() {
		var self = this, sec = this.root.parentNode && this.root.parentNode.parentNode,
		    grid = document.querySelector('#view .fs-ovl'), sys;

		if (!sec || !sec.classList || !sec.classList.contains('cbi-section'))
			return;
		if (!grid) {
			if (this.tries++ < 20)
				window.setTimeout(function() { self.place(); }, 150);
			return;
		}
		this.tries = 0;
		sys = grid.querySelector(':scope > .fs-ovl-sys');
		if (sec.parentNode !== grid || sec.previousElementSibling !== sys)
			grid.insertBefore(sec, sys ? sys.nextSibling : grid.firstChild);
		sec.classList.add('nj-ovl-ont');
		grid.classList.add('nj-ovl');
	}
};

return baseclass.extend({
	title: _('ONT'),

	load: function() {
		return card.load();
	},

	render: function(data) {
		var insert;

		card.update((data && data[0]) || {}, (data && data[1]) || []);
		insert = !card.root.isConnected;
		card.tries = 0;
		window.setTimeout(function() { card.place(); }, 0);
		/* the same node every poll, inserted only when not in the page yet */
		return insert ? card.root : null;
	}
});
