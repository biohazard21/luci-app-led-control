/* SPDX-License-Identifier: MIT
 * Deterministic source tarball and portable install bundle. Does not fake APKs.
 */
const fs = require('node:fs');
const path = require('node:path');
const zlib = require('node:zlib');
const crypto = require('node:crypto');
const root = path.resolve(__dirname, '..');
const out = path.join(root, 'dist');
const version = '0.2.0';
const executable = new Set(['install.sh', 'uninstall.sh', 'root/usr/libexec/led-control', 'root/usr/libexec/led-control-remove', 'root/usr/libexec/rpcd/led-control', 'root/etc/init.d/led-control', 'root/etc/uci-defaults/90-led-control', 'tests/backend.sh', 'tests/removal.sh']);
function files(dir, prefix = '') {
  return fs.readdirSync(dir, { withFileTypes: true }).sort((a, b) => a.name.localeCompare(b.name)).flatMap(entry => {
    if (['dist', '.git', '.tools'].includes(entry.name) || entry.name.endsWith('.log') || entry.name === 'install-router.ps1') return [];
    const name = prefix + entry.name;
    return entry.isDirectory() ? files(path.join(dir, entry.name), name + '/') : [name];
  });
}
function tar(entries) {
  const chunks = [];
  for (const entry of entries) {
    const header = Buffer.alloc(512);
    let name = entry.name, prefix = '';
    if (Buffer.byteLength(name) > 100) {
      let cut = name.lastIndexOf('/');
      while (cut >= 0 && Buffer.byteLength(name.slice(cut + 1)) > 100) cut = name.lastIndexOf('/', cut - 1);
      if (cut < 0) throw new Error('Tar path too long');
      prefix = name.slice(0, cut); name = name.slice(cut + 1);
      if (Buffer.byteLength(prefix) > 155) throw new Error('Tar prefix too long');
    }
    header.write(name, 0, 100);
    const octal = (value, offset, length) => header.write(value.toString(8).padStart(length - 1, '0') + '\0', offset, length);
    octal(entry.mode || 0o644, 100, 8);
    octal(0, 108, 8); octal(0, 116, 8);
    octal(entry.data.length, 124, 12); octal(0, 136, 12);
    header.fill(32, 148, 156);
    header[156] = 48;
    header.write('ustar\0', 257, 6); header.write('00', 263, 2);
    header.write('root', 265, 32); header.write('root', 297, 32);
    header.write(prefix, 345, 155);
    const checksum = header.reduce((sum, b) => sum + b, 0);
    header.write(checksum.toString(8).padStart(6, '0') + '\0 ', 148, 8);
    chunks.push(header, entry.data, Buffer.alloc((512 - entry.data.length % 512) % 512));
  }
  chunks.push(Buffer.alloc(1024));
  return Buffer.concat(chunks);
}
fs.mkdirSync(out, { recursive: true });
const entries = files(root).map(file => ({
  name: `luci-app-led-control-${version}/${file}`,
  mode: executable.has(file) ? 0o755 : 0o644,
  data: Buffer.from(fs.readFileSync(path.join(root, file), 'utf8').replace(/\r\n/g, '\n'))
}));
const sourceName = `luci-app-led-control-${version}-src.tar.gz`;
fs.writeFileSync(path.join(out, sourceName), zlib.gzipSync(tar(entries), { level: 9 }));
const installName = `luci-app-led-control-${version}-install.tar.gz`;
const installEntries = entries.filter(e => {
  const file = e.name.slice(`luci-app-led-control-${version}/`.length);
  return file.startsWith('root/') || file.startsWith('htdocs/') || ['install.sh', 'uninstall.sh', 'README.md', 'README.ru.md', 'LICENSE'].includes(file);
});
fs.writeFileSync(path.join(out, installName), zlib.gzipSync(tar(installEntries), { level: 9 }));
const sums = [sourceName, installName].map(name => `${crypto.createHash('sha256').update(fs.readFileSync(path.join(out, name))).digest('hex')}  ${name}`).join('\n') + '\n';
fs.writeFileSync(path.join(out, 'SHA256SUMS'), sums);
console.log(`Created ${sourceName} and ${installName}`);
