'use strict';
'require view';
'require rpc';
'require ui';

var status = rpc.declare({
	object: 'luci.fullcone',
	method: 'status'
});

var enable = rpc.declare({
	object: 'luci.fullcone',
	method: 'enable',
	params: [ 'zone', 'source', 'ports' ]
});

var disable = rpc.declare({
	object: 'luci.fullcone',
	method: 'disable'
});

function field(title, input) {
	return E('div', { 'class': 'cbi-value' }, [
		E('label', { 'class': 'cbi-value-title', 'for': input.id }, title),
		E('div', { 'class': 'cbi-value-field' }, input)
	]);
}

async function apply(request) {
	try {
		var result = await request;
		if (result.code !== 0) {
			ui.addNotification(_('FullCone NAT'), [
				E('p', {}, _('Could not apply the FullCone settings.')),
				E('pre', { 'style': 'white-space: pre-wrap' }, [ result.output || '' ])
			], 'danger');
			return;
		}
		location.reload();
	} catch (error) {
		ui.addNotification(_('FullCone NAT'),
			E('p', {}, [ _('Could not reach the FullCone configuration service.'), ' ', error.message ]),
			'danger');
	}
}

return view.extend({
	handleSave: null,
	handleSaveApply: null,
	handleReset: null,

	load: function() {
		return status();
	},

	render: function(state) {
		var stateText = state.active ? _('Active') :
			state.enabled ? _('Configured, but inactive') : _('Disabled');
		var zone = E('input', {
			'id': 'fullcone-zone',
			'type': 'text',
			'class': 'cbi-input-text',
			'value': state.zone || 'wan'
		});
		var source = E('input', {
			'id': 'fullcone-source',
			'type': 'text',
			'class': 'cbi-input-text',
			'value': state.source || '',
			'placeholder': '192.168.1.50/32'
		});
		var ports = E('input', {
			'id': 'fullcone-ports',
			'type': 'text',
			'class': 'cbi-input-text',
			'value': state.ports || '',
			'placeholder': '40000-44999'
		});
		var start = E('button', {
			'type': 'button',
			'class': 'btn cbi-button cbi-button-apply',
			'click': ui.createHandlerFn(this, function() {
				return apply(enable(zone.value.trim(), source.value.trim(), ports.value.trim()));
			})
		}, _('Apply and enable'));
		var stop = E('button', {
			'type': 'button',
			'class': 'btn cbi-button cbi-button-reset',
			'disabled': state.active || state.enabled ? null : '',
			'click': ui.createHandlerFn(this, function() {
				return apply(disable());
			})
		}, _('Disable'));

		return E('div', { 'class': 'cbi-map' }, [
			E('h2', {}, _('FullCone NAT')),
			E('div', { 'class': 'cbi-map-descr' },
				_('Apply FullCone NAT to IPv4 UDP from a selected LAN address or subnet.')),
			E('div', { 'class': 'cbi-section' }, [
				E('p', {}, [
					E('strong', {}, _('Rule status')), '　', stateText
				]),
				E('p', {}, state.loaded ? _('Kernel module loaded') : _('Kernel module is not loaded')),
				field(_('WAN firewall zone'), zone),
				field(_('LAN IPv4 address or CIDR'), source),
				field(_('External UDP port range'), ports),
				E('p', { 'class': 'cbi-section-descr' },
					_('Choose a range outside existing UDP port forwards, UPnP allocations and WAN services.'))
			]),
			E('div', { 'class': 'cbi-page-actions' }, [ start, ' ', stop ])
		]);
	}
});
