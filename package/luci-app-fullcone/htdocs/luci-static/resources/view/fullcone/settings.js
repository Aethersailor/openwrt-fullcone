'use strict';
'require view';
'require rpc';
'require ui';

var status = rpc.declare({
	object: 'luci.fullcone',
	method: 'status'
});

var apply = rpc.declare({
	object: 'luci.fullcone',
	method: 'apply',
	params: [ 'ipv4', 'ipv6' ]
});

var issues = {
	firewall_unavailable: _('The live firewall rules could not be read.'),
	module_unavailable: _('Kernel module is not loaded'),
	zone_layout: _('The firewall zone does not have the expected NAT and traffic policy chains.'),
	masquerade_position: _('No safe position before the masquerade rule was found.'),
	missing_rules: _('FullCone rules did not load. Check the system log.'),
	unexpected_rules: _('FullCone rules are incomplete or out of order. Check the system log.')
};

function familyField(title, input, state) {
	var details = [];
	if (state.active_zones.length)
		details.push(_('Zones with FullCone rules loaded (%s)').format(state.active_zones.join(', ')));
	if (state.error)
		details.push(issues[state.error] || _('Configured, but inactive'));
	for (var zone in (state.issues || {}))
		details.push(_('%s (%s)').format(zone, issues[state.issues[zone]] || _('Configured, but inactive')));

	if (!details.length) {
		if (!state.enabled)
			details.push(_('Disabled'));
		else if (!state.zones.length)
			details.push(_('No firewall zone has masquerading enabled for this address family.'));
		else
			details.push(_('Configured, but inactive'));
	}

	return E('div', { 'class': 'cbi-value' }, [
		E('label', { 'class': 'cbi-value-title', 'for': input.id }, title),
		E('div', { 'class': 'cbi-value-field' }, [ input ].concat(details.map(function(detail) {
			return E('p', { 'class': 'cbi-value-description' }, detail);
		})))
	]);
}

return view.extend({
	handleSave: null,
	handleSaveApply: null,
	handleReset: null,

	load: function() {
		return status();
	},

	render: function(state) {
		var ipv4 = E('input', { 'id': 'fullcone-ipv4', 'type': 'checkbox' });
		var ipv6 = E('input', { 'id': 'fullcone-ipv6', 'type': 'checkbox' });
		ipv4.checked = state.ipv4.enabled;
		ipv6.checked = state.ipv6.enabled;

		var save = E('button', {
			'class': 'btn cbi-button cbi-button-apply',
			'click': ui.createHandlerFn(this, async function() {
				try {
					var result = await apply(+ipv4.checked, +ipv6.checked);
					if (result.code === 0) {
						location.reload();
						return;
					}

					ui.addNotification(_('FullCone NAT'), [
						E('p', {}, _('Could not apply the FullCone settings.')),
						E('pre', { 'style': 'white-space: pre-wrap' }, [ result.output || '' ])
					], 'danger');
				} catch (error) {
					ui.addNotification(_('FullCone NAT'),
						E('p', {}, [ _('Could not reach the FullCone configuration service.'), ' ', error.message ]),
						'danger');
				}
			})
		}, _('Save & Apply'));

		var fields = [
			familyField(_('IPv4 FullCone NAT'), ipv4, state.ipv4),
			familyField(_('IPv6 FullCone NAT'), ipv6, state.ipv6)
		];

		if (state.legacy)
			fields.unshift(E('p', {}, _('Saving switches the previous address and port range rules to zone-based settings.')));
		if (!state.loaded && !state.enabled)
			fields.unshift(E('p', {}, _('Kernel module is not loaded')));

		return E('div', { 'class': 'cbi-map' }, [
			E('h2', {}, _('FullCone NAT')),
			E('div', { 'class': 'cbi-map-descr' },
				_('Apply FullCone NAT to UDP in firewall zones with masquerading enabled for the selected address family.')),
			E('div', { 'class': 'cbi-section' }, fields),
			E('div', { 'class': 'cbi-page-actions' }, [ save ])
		]);
	}
});
