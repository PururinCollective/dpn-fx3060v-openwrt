// SPDX-License-Identifier: Apache-2.0

'use strict';
'require baseclass';
'require nijika.common as nc';

/*
 * Status > Overview, System: two rows after Load Average, the OLT Vendor ID
 * (ME 131 OLT-G) and the VLANs the OLT provisioned with the UNI they apply
 * to (ME 171 extended VLAN tagging operation: PPTP Ethernet UNI, VEIP).
 *
 * The System section (luci-mod-status 10_system.js) builds its table again
 * on every poll; this include is rendered after it in the same poll and adds
 * the rows to the new table. Its own section stays hidden (render returns
 * null).
 *
 * Data: rpcd nijika olt (four omcicli queries), read every OLT_TTL ms and not
 * on every poll; wan_status for the WAN connection of a VLAN. No rows on a
 * mesh node (nijika.common meshNode).
 */

var OLT_TTL = 30000;

var CSS = '\
.nj-vls{display:flex;flex-wrap:wrap;gap:.35em}\
.nj-vc{display:inline-flex;align-items:center;gap:.4em;padding:.15em .3em .15em .5em;border:1px solid rgba(127,127,127,.35);border-radius:6px;background:rgba(127,127,127,.06)}\
.nj-vc b{font-weight:650;font-variant-numeric:tabular-nums;line-height:1.4}\
.nj-vc>b:only-child{padding-right:.2em}\
.nj-vb{display:inline-flex;flex-direction:column;gap:1px}\
.nj-bd{font:700 9px/1.25 sans-serif;letter-spacing:.04em;padding:0 .45em;border-radius:1em;border:1px solid currentColor;white-space:nowrap;text-align:center}\
.nj-bd.pptp{color:#4f8cf7;background:rgba(79,140,247,.14)}\
.nj-bd.veip{color:#2fbf71;background:rgba(47,191,113,.14)}\
.nj-bd.other{opacity:.75;background:rgba(127,127,127,.12)}\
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

/* the label of a UNI: G.988 9.3.13 association type 2 is a PPTP Ethernet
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

/* { vid: { key: side } } from the ME 171 rules; a rule that removes 3 tags
 * drops the frame. Without an ME 171 rule: the VLANs of the ME 84 tagging
 * filters, without a UNI. */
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
			out[vid] = out[vid] || {};
			out[vid][s.key] = s;
		});
	});

	if (!Object.keys(out).length)
		((olt.me84 || {}).instances || []).forEach(function(inst) {
			nc.vtfdVids(inst).forEach(function(vid) {
				if (vid > 0 && vid < 4096)
					out[vid] = out[vid] || {};
			});
		});

	return out;
}

function vlanChips(olt, wans) {
	var list = vlans(olt), vids = Object.keys(list).map(Number).sort(function(a, b) { return a - b; });

	if (!vids.length)
		return '-';

	return E('span', { 'class': 'nj-vls' }, [ E('style', {}, CSS) ].concat(vids.map(function(vid) {
		var sides = list[vid];
		var wan = L.toArray(wans).filter(function(w) { return +w.vid == vid; }).map(function(w) {
			return '%s: %s, %s'.format(w.name, nc.wanService(w), nc.wanMode(w));
		});
		var keys = [ 'pptp', 'veip', 'other' ].filter(function(k) { return sides[k]; });
		return E('span', { 'class': 'nj-vc', 'title': wan.length ? wan.join('\n') : _('No WAN connection on this VLAN') }, [
			E('b', {}, String(vid)),
			keys.length ? E('span', { 'class': 'nj-vb' }, keys.map(function(k) {
				return E('span', { 'class': 'nj-bd ' + k, 'title': sides[k].title }, sides[k].text);
			})) : ''
		]);
	})));
}

/* the table of the System section, found by its title */
function systemTable() {
	var secs = document.querySelectorAll('#view .cbi-section'), i, h;

	for (i = 0; i < secs.length; i++) {
		h = secs[i].querySelector('.cbi-title h3, h3');
		if (h && h.firstChild && String(h.firstChild.textContent).trim() == _('System'))
			return secs[i].querySelector('table.table');
	}
	return null;
}

function row(label, value, title) {
	return E('tr', { 'class': 'tr nj-sysrow' }, [
		E('td', { 'class': 'td left', 'width': '33%' }, [ label ]),
		E('td', { 'class': 'td left', 'title': title || null }, [ value ])
	]);
}

var olt = null, oltAt = 0;

return baseclass.extend({
	title: _('OLT'),

	load: function() {
		return nc.meshNode().then(function(mn) {
			var now = Date.now();

			/* a mesh node has no OLT */
			if (mn.node)
				return [ null, [], true ];

			if (!olt || now - oltAt > OLT_TTL) {
				oltAt = now;
				olt = L.resolveDefault(nc.callOlt(), {}).then(function(r) {
					/* read again on the next poll after an error */
					if (!r || r.error)
						oltAt = 0;
					return r || {};
				});
			}
			return Promise.all([ olt, nc.wanStatus(), false ]);
		});
	},

	render: function(data) {
		var o = (data && data[0]) || {}, wans = (data && data[1]) || [], table = systemTable(), g131, vendor;

		if (!table)
			return null;

		/* a hidden System section keeps its table: the rows of the last poll go */
		table.querySelectorAll('.nj-sysrow').forEach(function(tr) { tr.remove(); });
		if (data && data[2])
			return null;

		g131 = ((o.me131 || {}).instances || [])[0];
		vendor = meText(o.me131, 'OltVendorId');
		table.appendChild(row(_('OLT Vendor ID'), vendor || '-', g131 ? nc.attr(g131, 'OltVendorId') : null));
		table.appendChild(row(_('VLANs'), o.error ? '-' : vlanChips(o, wans)));
		return null;
	}
});
