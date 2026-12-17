const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const cp = require('node:child_process');
const root = path.resolve(__dirname, '..');
const shell = process.env.SH || '/bin/sh';
const fixture = fs.mkdtempSync(path.join(os.tmpdir(), 'led-control-test-'));
const portable = p => p.replace(/\\/g, '/');
const backend = path.join(root, 'root/usr/libexec/led-control');
try {
  for (const file of ['root/usr/libexec/led-control', 'root/usr/libexec/led-control-remove', 'root/etc/init.d/led-control', 'root/usr/libexec/rpcd/led-control', 'root/etc/uci-defaults/90-led-control', 'install.sh', 'uninstall.sh', 'tests/backend.sh', 'tests/removal.sh']) {
    cp.execFileSync(shell, ['-n', path.join(root, file)], { stdio: 'inherit' });
  }
  cp.execFileSync(process.execPath, ['--check', path.join(root, 'htdocs/luci-static/resources/view/led-control/settings.js')], { stdio: 'inherit' });
  for (const file of ['root/usr/share/rpcd/acl.d/luci-app-led-control.json', 'root/usr/share/luci/menu.d/luci-app-led-control.json']) JSON.parse(fs.readFileSync(path.join(root, file), 'utf8'));
  const acl = JSON.parse(fs.readFileSync(path.join(root, 'root/usr/share/rpcd/acl.d/luci-app-led-control.json'), 'utf8'))['luci-app-led-control'];
  if (acl.write.file || JSON.stringify(acl).includes('/bin/sh')) throw new Error('Unexpected shell/filesystem ACL');
  if (JSON.stringify(acl.read.file) !== '{"/var/run/led-control-removal/result.json":["read"]}') throw new Error('Unexpected result-file ACL');
  if (acl.read.ubus['led-control'].includes('remove') || JSON.stringify(acl.write.ubus) !== '{"led-control":["remove"]}') throw new Error('Removal must be write-only and fixed-purpose');
  if (JSON.stringify(acl.write.uci) !== '["led-control"]') throw new Error('Unexpected write scope');
  cp.execFileSync(shell, [portable(path.join(root, 'tests/backend.sh')), portable(backend), portable(process.execPath), portable(path.join(root, 'tests/fs-helper.cjs'))], {
    stdio: 'inherit', env: { ...process.env, LED_CONTROL_TEST_ROOT: portable(fixture) }
  });
  cp.execFileSync(shell, [portable(path.join(root, 'tests/removal.sh')), portable(path.join(root, 'root/usr/libexec/led-control-remove')), portable(process.execPath), portable(path.join(root, 'tests/fs-helper.cjs'))], {
    stdio: 'inherit', env: { ...process.env, LED_CONTROL_TEST_ROOT: portable(fixture) }
  });
  console.log('PASS: shell/JS syntax, JSON metadata and restricted ACL');
  require('./ui.cjs')().catch(error => { console.error(error); process.exitCode = 1; });
} finally {
  fs.rmSync(fixture, { recursive: true, force: true });
}
