// Renders every brand PNG / icon from the SVG sources.
// Run from the repo root:  node brand/render.mjs   (needs `sharp` and `png-to-ico`)
import sharp from 'sharp';
import pngToIco from 'png-to-ico';
import { readFileSync, writeFileSync, mkdirSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const out = (...p) => { const f = join(here, ...p); mkdirSync(dirname(f), { recursive: true }); return f; };
const svg = (name) => readFileSync(join(here, name));
const png = (name, file, width, opts = {}) =>
  sharp(svg(name), { density: 384 }).resize({ width }).png(opts).toFile(out('png', file));

// Wordmarks
await png('swavo-wordmark-light.svg', 'swavo-wordmark-light.png', 1280);
await png('swavo-wordmark-dark.svg', 'swavo-wordmark-dark.png', 1280);
await png('swavo-symbol-light.svg', 'swavo-symbol-light.png', 512);
await png('swavo-symbol-dark.svg', 'swavo-symbol-dark.png', 512);
await png('swavo-app-icon.svg', 'swavo-app-icon.png', 1024);
await png('swavo-banner-light.svg', 'swavo-banner-light.png', 1600);
await png('swavo-banner-dark.svg', 'swavo-banner-dark.png', 1600);

// Android launcher icons (legacy densities) + notification icon
const densities = { mdpi: 48, hdpi: 72, xhdpi: 96, xxhdpi: 144, xxxhdpi: 192 };
for (const [d, size] of Object.entries(densities)) {
  await sharp(svg('swavo-app-icon.svg'), { density: 384 }).resize(size, size).png()
    .toFile(out('android', `mipmap-${d}`, 'ic_launcher.png'));
  await sharp(svg('swavo-app-icon-round.svg'), { density: 384 }).resize(size, size).png()
    .toFile(out('android', `mipmap-${d}`, 'ic_launcher_round.png'));
  await sharp(svg('swavo-notch.svg'), { density: 384 }).resize(size, size).png()
    .toFile(out('android', `mipmap-${d}`, 'ic_stat_swavo.png'));
}

// Windows .ico
const icoSizes = [16, 24, 32, 48, 64, 128, 256];
const pngs = await Promise.all(icoSizes.map(async (s) => {
  const f = out('ico', `swavo-${s}.png`);
  await sharp(svg('swavo-app-icon.svg'), { density: 384 }).resize(s, s).png().toFile(f);
  return f;
}));
writeFileSync(out('swavo.ico'), await pngToIco(pngs));
console.log('brand assets rendered');
