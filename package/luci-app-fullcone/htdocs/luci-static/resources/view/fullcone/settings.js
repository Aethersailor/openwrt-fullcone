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

function familyField(title, input, state) {
	var detail = state.active_zones.length
		? _('Active zones: %s').format(state.active_zones.join(', '))
		: state.enabled
			? _('Configured, but inactive')
			: _('Disabled');

	return E('div', { 'class': 'cbi-value' }, [
		E('label', { 'class': 'cbi-value-title', 'for': input.id }, title),
		E('div', { 'class': 'cbi-value-field' }, [ input, E('p', { 'class': 'cbi-value-description' }, detail) ])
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
		if (!state.loaded)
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
