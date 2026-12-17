const fs = require('node:fs');
const vm = require('node:vm');
const path = require('node:path');
const assert = require('node:assert/strict');
async function testUI() {
  let map, applied = 0, modal, removeCalls = 0, resultReads = 0, discarded = 0;
  let removalStatus = { state: 'done' }, accepted = true, readFails = false;
  const updates = [];
  const values = { enabled: '1', mode: 'auto', start: '22:00', end: '08:00', night_mode: 'steady', steady_led: 'blue:wan-online', brightness: '100', leds: [] };
  function E(tag, attrs, children) {
    return { tag, attrs: attrs || {}, children, style: {}, textContent: '' };
  }
  class Map {
    constructor() { map = this; this.options = {}; }
    section() { return { option: (_type, key) => {
      const option = { option: key, map: this, choices: [], value(v) { this.choices.push(v); }, depends() {}, formvalue() { return values[key]; } };
      this.options[key] = option;
      return option;
    } }; }
    lookupOption(key) { return [this.options[key]]; }
    render() { return Promise.resolve(E('form')); }
    save() { return Promise.resolve(); }
  }
  const status = { running: true, mode: 'day', valid_config: true, time: '2026-12-17 12:00:00 MSK', leds: [
    { id: 'blue:wan-online', supported: true, selected: true, trigger: 'netdev', brightness: '1', max_brightness: '1' },
    { id: 'blue:power', supported: true, selected: true, trigger: 'none', brightness: '1', max_brightness: '1' },
    { id: 'mt76-phy0', supported: true, selected: false, trigger: 'phy0tpt', brightness: '0', max_brightness: '255' },
    { id: 'white:status', supported: true, selected: false, trigger: 'none', brightness: '128', max_brightness: '255' }
  ] };
  const context = vm.createContext({
    E, L: { hasViewPermission: () => true, url: (...args) => '/' + args.join('/') },
    window: { location: {}, setTimeout: fn => fn() },
    view: { extend: v => v }, form: { Map },
    uci: { load: async () => {}, set: (...args) => updates.push(args), save: async () => {} },
    rpc: { declare: spec => spec.method === 'remove' ? async () => { removeCalls++; return { accepted }; }
      : spec.method === 'revert' ? async config => { assert.equal(config, 'led-control'); discarded++; }
      : async () => status },
    fs: { read: async file => { assert.equal(file, '/var/run/led-control-removal/result.json'); resultReads++; if (readFails) throw new Error('RPC disconnected'); return JSON.stringify(removalStatus); } },
    poll: { add() {}, remove() {} },
    ui: { createHandlerFn: (_ctx, fn) => fn, changes: { apply: async () => { applied++; } },
      showModal: (title, children) => { modal = { title, children }; }, hideModal: () => { modal = null; } },
    cbi_update_table: () => {}
  });
  vm.runInContext("String.prototype.format = function(...args) { let i=0; return this.replace(/%s/g, () => args[i++]); };", context);
  const code = fs.readFileSync(path.join(__dirname, '../htdocs/luci-static/resources/view/led-control/settings.js'), 'utf8');
  const view = vm.runInContext(`(function(){${code}\n})()`, context);
  const page = await view.render(await view.load());
  assert.equal(page.tag, 'div');
  for (const key of ['start', 'end']) {
    assert.equal(map.options[key].validate('main', values[key]), true);
    assert.notEqual(map.options[key].validate('main', '24:00'), true);
    assert.equal(map.options[key].retain, true);
  }
  values.end = '22:00';
  assert.notEqual(map.options.start.validate('main', '22:00'), true);
  values.end = '08:00';
  assert.equal(map.options.steady_led.validate('main', 'blue:wan-online'), true);
  values.leds = ['blue:power'];
  assert.notEqual(map.options.steady_led.validate('main', 'blue:wan-online'), true);
  values.leds = [];
  assert.notEqual(map.options.steady_led.validate('main', 'mt76-phy0'), true);
  assert.notEqual(map.options.steady_led.validate('main', '../escape'), true);
  assert.deepEqual(map.options.brightness.choices, ['0', '100']);
  assert.notEqual(map.options.brightness.validate('main', '25'), true, 'binary LEDs do not expose fake dimming');
  const buttons = page.children[2].children[2].children;
  assert.equal(buttons.length, 4);
  await buttons[1].attrs.click();
  assert.equal(modal.title, 'Яркость индикаторов');
  assert.equal(modal.children[1].children.length, 2, 'internal mt76 brightness must not imply physical dimming');
  modal.children[1].value = '0';
  await modal.children[2].children[1].attrs.click();
  assert.equal(applied, 1);
  assert.equal(updates[0][0], 'led-control');
  assert.equal(updates[1][3], 'brightness');
  assert.equal(updates[2][3], '0');
  values.leds = ['white:status'];
  assert.equal(map.options.brightness.validate('main', '25'), true);
  await buttons[1].attrs.click();
  assert.equal(modal.children[1].children.length, 5);
  modal.children[1].value = '50';
  await modal.children[2].children[1].attrs.click();
  assert.equal(updates.at(-1)[3], '50');
  status.leds.find(led => led.id === 'white:status').max_brightness = '2';
  await buttons[1].attrs.click();
  assert.equal(modal.children[1].children.length, 3, 'low-resolution dimmer has three meaningful levels');
  modal.children[2].children[0].attrs.click();
  status.leds.find(led => led.id === 'white:status').max_brightness = '255';
  values.leds = [];
  const removeButton = page.children[4].children[2];
  removeButton.attrs.click();
  assert.equal(removeCalls, 0, 'confirmation must precede RPC');
  assert.equal(discarded, 0);
  modal.children[2].children[0].attrs.click();
  assert.equal(modal, null, 'cancel leaves package installed');
  assert.equal(removeCalls, 0);
  removeButton.attrs.click();
  await modal.children[2].children[1].attrs.click();
  assert.equal(removeCalls, 1);
  assert.equal(discarded, 1, 'own pending UCI changes are removed before uninstall');
  assert.equal(resultReads, 1);
  assert.equal(modal.title, 'Пакет удалён');
  assert.match(modal.children[0].children, /настройки расписания удалены/);

  removalStatus = { state: 'error', message: 'Restore failed' };
  let retryPage = await view.render(await view.load());
  retryPage.children[4].children[2].attrs.click();
  await modal.children[2].children[1].attrs.click();
  assert.equal(modal.title, 'Удаление не подтверждено');

  accepted = false;
  const beforeReads = resultReads;
  retryPage = await view.render(await view.load());
  retryPage.children[4].children[2].attrs.click();
  await modal.children[2].children[1].attrs.click();
  assert.equal(resultReads, beforeReads, 'rejected requests must not poll stale success');
  assert.equal(modal.title, 'Удаление не подтверждено');

  accepted = true; readFails = true;
  retryPage = await view.render(await view.load());
  retryPage.children[4].children[2].attrs.click();
  await modal.children[2].children[1].attrs.click();
  assert.equal(modal.title, 'Удаление не подтверждено', 'missing endpoint is not success');
  console.log('PASS: LuCI render, validation, mode apply, removal confirmation/cancel, success, failure and timeout');
}
module.exports = testUI;
