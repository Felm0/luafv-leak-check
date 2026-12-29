// Draws chart.svg from 15-starts-handles.csv:  node results/chart.js
const fs = require('fs'), path = require('path');
const rows = fs.readFileSync(path.join(__dirname, '15-starts-handles.csv'), 'utf8').trim().split(/\r?\n/).slice(1).map(l => l.split(','));
const cases = [['gcm-2.6.1-32bit', 'Git Credential Manager 2.6.1 (32-bit)', '#d1603d'], ['gcm-3.0.2-64bit', 'Git Credential Manager 3.0.2 (64-bit)', '#2e8b63'],
  ['empty-32bit-without-manifest', 'Empty 32-bit program, no manifest', '#d1603d'], ['empty-32bit-without-manifest-virtualization-off', 'Same program, virtualization off', '#2e8b63']];
const X = 300, U = 7.5;
let s = '', y = 62;
for (const [key, label, color] of cases) {
  const v = rows.filter(r => r[0] === key).map(r => Number(r[3]));
  s += `<text x="${X - 14}" y="${y + 36}" text-anchor="end">${label}</text>`;
  v.forEach((n, i) => { const w = Math.max(n, 0) * U; s += `<rect x="${X}" y="${y + i * 13}" width="${Math.max(w, 2)}" height="10" fill="${color}"/><text class="n" x="${X + w + 7}" y="${y + i * 13 + 9}">${n}</text>`; });
  y += 84;
}
fs.writeFileSync(path.join(__dirname, 'chart.svg'), `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 680 ${y}" role="img" aria-label="Handles left open in System after 15 starts, five rounds per case"><style>text{font:13px system-ui,sans-serif;fill:#222}.n{font-size:11px}.t{font-size:16px;font-weight:600}</style><rect width="680" height="${y}" fill="#fff"/><text class="t" x="16" y="28">Handles left open in System after 15 starts</text><text x="16" y="47">Each bar is one round. Lower is better.</text>${s}</svg>\n`);
