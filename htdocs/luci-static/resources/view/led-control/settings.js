'use strict';
'require view';
'require form';
'require uci';
'require rpc';
'require poll';
'require ui';
'require fs';

var callStatus = rpc.declare({ object: 'led-control', method: 'status', expect: {} });
var callRemove = rpc.declare({ object: 'led-control', method: 'remove', expect: {} });
var callDiscardChanges = rpc.declare({ object: 'uci', method: 'revert', params: ['config'], reject: true });
var labels = {
	day: 'Штатная индикация',
	off: 'Индикаторы выключены',
	steady: 'Один индикатор горит постоянно',
	brightness: 'Заданная яркость',
	error: 'Ошибка — проверьте настройки и системный журнал'
};
var names = {
	'blue:power': 'Питание',
	'blue:wan-online': 'Internet',
	'blue:wan': 'WAN',
	'blue:lan': 'LAN',
	'blue:wlan-2ghz': 'Wi-Fi 2,4 ГГц',
	'blue:wlan-5ghz': 'Wi-Fi 5 ГГц',
	'red:fault': 'Красный Fault',
	'red:wps': 'Красный WPS'
};

function ledName(id) {
	if (/^mt76-phy/.test(id)) return id + ' (внутренний LED драйвера)';
	return names[id] ? '%s (%s)'.format(names[id], id) : id;
}

function brightnessLevels(leds, selected) {
	if (typeof selected === 'string') selected = selected.split(/\s+/).filter(Boolean);
	selected = selected || [];
	var managed = leds.filter(function(led) {
		return led.supported && (selected.length ? selected.indexOf(led.id) >= 0 : !/^mt76-phy/.test(led.id));
	});
	var dimmable = managed.length > 0 && managed.every(function(led) { return Number(led.max_brightness) > 1; });
	if (!dimmable) return ['0', '100'];
	return managed.every(function(led) { return Number(led.max_brightness) >= 4; })
		? ['0', '25', '50', '75', '100'] : ['0', '50', '100'];
}

function validateTime(sectionId, value) {
	if (!/^([01][0-9]|2[0-3]):[0-5][0-9]$/.test(value || ''))
		return 'Укажите время в формате ЧЧ:ММ, например 22:00.';
	var other = this.map.lookupOption(this.option === 'start' ? 'end' : 'start', sectionId)[0];
	if (other && other.formvalue(sectionId) === value)
		return 'Время выключения и включения должно различаться.';
	return true;
}

return view.extend({
	load: function() {
		return Promise.all([uci.load('led-control'), callStatus()]);
	},

	render: function(data) {
		var status = data[1], m, s, o;
		var leds = status.leds || [];
		var initiallySelected = leds.filter(function(led) { return led.selected; }).map(function(led) { return led.id; });
		var levels = brightnessLevels(leds, initiallySelected);
		var modeText = E('strong', {}, labels[status.mode] || status.mode || 'Ожидание службы');
		var timeText = E('span', {}, status.time || 'Время недоступно');
		var warning = E('p', { 'class': 'alert-message warning', 'style': status.valid_config ? 'display:none' : '' },
			'Настройки некорректны. Проверьте время и выбор постоянного индикатора.');
		var ledTable = E('table', { 'class': 'table' }, [
			E('tr', { 'class': 'tr table-titles' }, [
				E('th', { 'class': 'th' }, 'Индикатор'),
				E('th', { 'class': 'th' }, 'Триггер'),
				E('th', { 'class': 'th' }, 'Яркость'),
				E('th', { 'class': 'th' }, 'Управляется LED-Control')
			])
		]);
		function updateStatus(value) {
			modeText.textContent = value.running === false
				? 'Служба не запущена — проверьте системный журнал'
				: labels[value.mode] || value.mode || 'Ожидание службы';
			if (value.mode === 'brightness') modeText.textContent += ' — ' + value.brightness_percent + '%';
			timeText.textContent = value.time || 'Время недоступно';
			warning.style.display = value.valid_config ? 'none' : '';
			cbi_update_table(ledTable, (value.leds || []).map(function(led) {
				return [ledName(led.id), led.trigger, '%s / %s'.format(led.brightness, led.max_brightness),
					!led.supported ? 'Триггер не поддерживается' : led.selected ? 'Да' : 'Нет'];
			}), E('em', {}, 'Доступные индикаторы не найдены.'));
		}

		m = new form.Map('led-control', 'LED-Control',
			'Управляет только подсветкой. Интернет, Wi-Fi и LAN продолжают работать. ' +
			'При возврате в штатный режим восстанавливаются исходные триггеры и параметры индикаторов.');
		s = m.section(form.NamedSection, 'main', 'settings', 'Режим и расписание');
		s.anonymous = true;
		o = s.option(form.Flag, 'enabled', 'Включить управление индикаторами');
		o.rmempty = false;
		o = s.option(form.ListValue, 'mode', 'Режим');
		o.value('auto', 'Автоматически по расписанию');
		o.value('day', 'Штатная индикация');
		o.value('off', 'Выключить индикаторы');
		o.value('brightness', 'Заданная яркость — без мигания');
		o.value('steady', 'Оставить один постоянно горящий индикатор');
		o.default = 'auto';
		o.rmempty = false;
		o.depends('enabled', '1');
		o.retain = true;
		o = s.option(form.Value, 'start', 'Выключать в');
		o.default = '22:00';
		o.placeholder = '22:00';
		o.validate = validateTime;
		o.rmempty = false;
		o.depends({ enabled: '1', mode: 'auto' });
		o.retain = true;
		o = s.option(form.Value, 'end', 'Включать в');
		o.default = '08:00';
		o.placeholder = '08:00';
		o.validate = validateTime;
		o.rmempty = false;
		o.depends({ enabled: '1', mode: 'auto' });
		o.retain = true;
		o = s.option(form.ListValue, 'night_mode', 'Действие по расписанию');
		o.value('off', 'Погасить выбранные индикаторы');
		o.value('steady', 'Оставить один постоянно горящий');
		o.value('brightness', 'Задать яркость выбранных индикаторов');
		o.rmempty = false;
		o.depends({ enabled: '1', mode: 'auto' });
		o.retain = true;
		o = s.option(form.ListValue, 'brightness', 'Яркость',
			levels.length > 2
				? 'Доступные уровни яркости с учётом диапазона драйвера. Выбранные индикаторы светят постоянно; значения округляются до аппаратных ступеней.'
				: 'Среди выбранных LED есть индикаторы только с состояниями «Выкл.» и «Вкл.». Промежуточная яркость для них недоступна.');
		levels.forEach(function(level) {
			o.value(level, level === '0' ? 'Выключено' : levels.length === 2 ? 'Включено (100%)' : level + '%');
		});
		o.default = '100';
		o.rmempty = false;
		o.retain = true;
		o.depends({ enabled: '1', mode: 'brightness' });
		o.depends({ enabled: '1', mode: 'auto', night_mode: 'brightness' });
		o.validate = function(sectionId, value) {
			var selected = this.map.lookupOption('leds', sectionId)[0].formvalue(sectionId);
			return brightnessLevels(leds, selected).indexOf(value) >= 0 || 'Выбранные LED не поддерживают этот уровень яркости.';
		};
		o = s.option(form.MultiValue, 'leds', 'Индикаторы для управления',
			'Пустой выбор — автоматически все поддерживаемые индикаторы, кроме внутренних mt76-phy*. ' +
			'Остальные индикаторы сохраняют штатную работу.');
		leds.forEach(function(led) { if (led.supported) o.value(led.id, ledName(led.id)); });
		o.depends('enabled', '1');
		o.retain = true;
		o = s.option(form.ListValue, 'steady_led', 'Постоянно горящий индикатор',
			'Он будет гореть независимо от наличия интернета. Индикатор должен входить в выбор для управления.');
		leds.forEach(function(led) { if (led.supported) o.value(led.id, ledName(led.id)); });
		o.rmempty = false;
		o.depends({ enabled: '1', mode: 'steady' });
		o.depends({ enabled: '1', mode: 'auto', night_mode: 'steady' });
		o.retain = true;
		o.validate = function(sectionId, value) {
			var selected = this.map.lookupOption('leds', sectionId)[0].formvalue(sectionId) || [];
			if (typeof selected === 'string') selected = selected.split(/\s+/).filter(Boolean);
			if (selected.length && selected.indexOf(value) < 0)
				return 'Добавьте этот индикатор в список для управления.';
			if (!selected.length && /^mt76-phy/.test(value))
				return 'Для внутреннего mt76-индикатора нужен явный выбор в списке управления.';
			return leds.some(function(led) { return led.id === value && led.supported; }) || 'Выберите доступный индикатор.';
		};

		return m.render().then(function(formNode) {
			var removing = false;
			var refreshStatus = function() {
				if (removing) return Promise.resolve();
				return callStatus().then(updateStatus).catch(function() {
					modeText.textContent = 'Служба недоступна — проверьте системный журнал';
				});
			};
			function showRemovalResult(success, message) {
				ui.showModal(success ? 'Пакет удалён' : 'Удаление не подтверждено', [
					E('p', {}, message),
					E('div', { 'class': 'right' }, [E('button', {
						'class': 'cbi-button cbi-button-neutral', 'type': 'button',
						'click': function() { window.location.href = L.url('admin', 'system', 'system'); }
					}, 'Перейти к настройкам системы')])
				]);
			}
			function waitRemoval(attempt) {
				return fs.read('/var/run/led-control-removal/result.json').then(function(text) {
					var result = JSON.parse(text);
					if (result.state === 'done') {
						showRemovalResult(true, 'Штатная индикация OpenWrt восстановлена. LED-Control, его служба и настройки расписания удалены.');
						return true;
					}
					if (result.state === 'error') {
						showRemovalResult(false, 'Удаление завершилось с ошибкой. Подробности: ' + result.message + ' Журнал: /var/run/led-control-removal/remove.log');
						return true;
					}
					return false;
				}).catch(function() { return false; }).then(function(done) {
					if (done) return;
					if (attempt >= 45) {
						showRemovalResult(false, 'Не удалось получить результат за 45 секунд. Не запускайте удаление повторно: обновите LuCI и проверьте /var/run/led-control-removal/result.json. При перезапуске rpcd может потребоваться повторный вход.');
						return;
					}
					return new Promise(function(resolve) { window.setTimeout(resolve, 1000); }).then(function() { return waitRemoval(attempt + 1); });
				});
			}
			function confirmRemoval() {
				ui.showModal('Удалить LED-Control полностью?', [
					E('p', {}, 'Сначала восстановится штатная индикация OpenWrt. Затем будут удалены LED-Control, его служба и все его настройки. Если восстановление не удалось, удаление остановится.'),
					E('p', {}, 'Несохранённые изменения формы будут потеряны. Эта страница перестанет быть доступна.'),
					E('div', { 'class': 'right' }, [
						E('button', { 'class': 'cbi-button cbi-button-neutral', 'type': 'button', 'click': ui.hideModal }, 'Отмена'),
						E('button', { 'class': 'cbi-button cbi-button-negative', 'type': 'button',
							'click': ui.createHandlerFn(null, function() {
								if (removing) return Promise.resolve();
								removing = true;
								poll.remove(refreshStatus);
								ui.showModal('Удаление пакета', [E('p', { 'class': 'spinning' }, 'Восстановление индикаторов и удаление. Подождите…')]);
								return callDiscardChanges('led-control').then(function() { return callRemove(); }).then(function(result) {
									if (!result.accepted) {
										removing = false;
										poll.add(refreshStatus, 5);
										showRemovalResult(false, result.message || 'Роутер не принял запрос удаления.');
										return;
									}
									return waitRemoval(0);
								}).catch(function() {
									showRemovalResult(false, 'Связь с роутером прервалась. Удаление могло начаться: проверьте /var/run/led-control-removal/result.json перед повторной попыткой.');
								});
							})
						}, 'Удалить пакет')
					])
				]);
			}
			function setMode(mode, brightness) {
				return m.save().then(function() {
					uci.set('led-control', 'main', 'enabled', '1');
					uci.set('led-control', 'main', 'mode', mode);
					if (brightness != null) uci.set('led-control', 'main', 'brightness', brightness);
					return uci.save();
				}).then(function() { return ui.changes.apply(); });
			}
			function showBrightness() {
				var selected = m.lookupOption('leds', 'main')[0].formvalue('main');
				var available = brightnessLevels(leds, selected);
				var preset = m.lookupOption('brightness', 'main')[0].formvalue('main') || '100';
				if (available.indexOf(preset) < 0) preset = '100';
				var input = E('select', { 'class': 'cbi-input-select', 'aria-label': 'Уровень яркости' }, available.map(function(level) {
					return E('option', { value: level, selected: level === preset || null },
						level === '0' ? 'Выключить' : available.length === 2 ? 'Включить без мигания' : level + '%');
				}));
				ui.showModal('Яркость индикаторов', [
					E('p', {}, available.length > 2
						? 'Выберите постоянный уровень яркости для управляемых индикаторов.'
						: 'Аппаратная регулировка яркости выбранных LED недоступна: только выключение или постоянное свечение.'),
					input,
					E('div', { 'class': 'right' }, [
						E('button', { 'class': 'cbi-button cbi-button-neutral', 'type': 'button', 'click': ui.hideModal }, 'Отмена'),
						E('button', { 'class': 'cbi-button cbi-button-apply', 'type': 'button',
							'click': ui.createHandlerFn(null, function() { ui.hideModal(); return setMode('brightness', input.value || preset); }) }, 'Применить')
					])
				]);
			}
			var buttons = E('div', { 'class': 'cbi-section' }, [
				E('h3', {}, 'Ручное управление'),
				E('p', {}, 'Кнопки сохраняют текущие поля формы и переключают режим. Изменения применяются в течение 10 секунд.'),
				E('div', { 'class': 'cbi-section-actions' }, [
					['day', 'Штатный режим'], ['brightness', 'Яркость…'], ['steady', 'Оставить один'], ['auto', 'По расписанию']
				].map(function(item) {
					return E('button', { 'class': 'cbi-button cbi-button-action', 'type': 'button',
						'disabled': !L.hasViewPermission() || null,
						'click': ui.createHandlerFn(null, function() { return item[0] === 'brightness' ? showBrightness() : setMode(item[0]); }) }, item[1]);
				}))
			]);
			updateStatus(status);
			poll.add(refreshStatus, 5);
			return E('div', {}, [
				E('div', { 'class': 'cbi-section' }, [
					E('h3', {}, 'Сейчас'), E('p', {}, modeText),
					E('p', {}, ['Время роутера: ', timeText]), warning,
					E('p', {}, 'В период от выключения до включения применяется выбранное действие. Затем возвращается штатная индикация. Используется часовой пояс роутера.')
				]), formNode, buttons,
				E('div', { 'class': 'cbi-section' }, [E('h3', {}, 'Индикаторы роутера'), ledTable]),
				E('div', { 'class': 'cbi-section' }, [
					E('h3', {}, 'Удаление пакета'),
					E('p', {}, 'Полностью удалить LED-Control и его настройки, восстановив штатную индикацию OpenWrt.'),
					E('button', { 'class': 'cbi-button cbi-button-negative', 'type': 'button',
						'disabled': !L.hasViewPermission() || null, 'click': confirmRemoval }, 'Удалить пакет…')
				])
			]);
		});
	}
});
