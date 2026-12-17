/* Test-only filesystem adapter for Windows Git sh, which ships without coreutils. */
const fs = require('node:fs');
const path = require('node:path');
const [action, ...args] = process.argv.slice(2);
const base = path.resolve(process.env.LED_CONTROL_TEST_ROOT);
function safe(p) {
  const resolved = path.resolve(p);
  if (resolved !== base && !resolved.startsWith(base + path.sep)) throw new Error('Outside test fixture');
  return resolved;
}
if (action === 'mkdir') {
  for (const p of args.filter(a => a !== '-p')) fs.mkdirSync(safe(p), { recursive: args.includes('-p') });
} else if (action === 'rm') {
  for (const p of args.filter(a => !a.startsWith('-'))) fs.rmSync(safe(p), { recursive: true, force: true });
} else if (action === 'mv') {
  fs.renameSync(safe(args[0]), safe(args[1]));
} else if (action === 'cp') {
  fs.copyFileSync(safe(args[0]), safe(args[1]));
} else if (action === 'rmdir') {
  fs.rmdirSync(safe(args[0]));
} else if (action === 'init') {
  fs.rmSync(base, { recursive: true, force: true });
  fs.mkdirSync(path.join(base, 'run', 'saved'), { recursive: true });
  const leds = {
    power: { trigger: '[none] timer heartbeat default-on netdev phy0tpt', brightness: '1' },
    internet: { trigger: 'none timer heartbeat default-on [netdev] phy0tpt', brightness: '0', device_name: 'wan', interval: '50', link: '1', tx: '0', rx: '0' },
    wifi: { trigger: 'none timer heartbeat default-on netdev [phy0tpt]', brightness: '1' },
    'mt76-phy0': { trigger: 'none timer heartbeat default-on netdev [phy0tpt]', brightness: '0' },
    dimmer: { trigger: '[none] timer heartbeat default-on netdev phy0tpt', brightness: '128', max_brightness: '255' }
  };
  for (const [id, attrs] of Object.entries(leds)) {
    const dir = path.join(base, 'leds', id);
    fs.mkdirSync(dir, { recursive: true });
    for (const [key, value] of Object.entries({ max_brightness: '1', ...attrs })) fs.writeFileSync(path.join(dir, key), value + '\n');
  }
} else if (action === 'normalize') {
  // Real sysfs formats a written trigger as a bracketed entry on the next read.
  for (const id of fs.readdirSync(path.join(base, 'leds'))) {
    const p = path.join(base, 'leds', id, 'trigger');
    const trigger = fs.readFileSync(p, 'utf8').trim();
    if (!trigger.includes('[')) fs.writeFileSync(p, `[${trigger}]\n`);
  }
} else throw new Error('Unknown fixture operation');
