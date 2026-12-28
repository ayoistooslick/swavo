// Renders every brand PNG / icon from the SVG sources and copies them into the apps.
// Run from the repo root:  cd brand && npm install && node render.mjs
// Needs sharp and png-to-ico (see brand/package.json).
import sharp from 'sharp';
import pngToIco from 'png-to-ico';
import { readFileSync, writeFileSync, mkdirSync, copyFileSync, rmSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const root = join(here, '..');
const out = (...p) => { const f = join(here, ...p); mkdirSync(dirname(f), { recursive: true }); return f; };
const appOut = (...p) => { const f = join(root, ...p); mkdirSync(dirname(f), { recursive: true }); return f; };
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

  // Copy into the Android app resources.
  copyFileSync(out('android', `mipmap-${d}`, 'ic_launcher.png'), appOut('android/app/src/main/res', `mipmap-${d}`, 'ic_launcher.png'));
  copyFileSync(out('android', `mipmap-${d}`, 'ic_launcher_round.png'), appOut('android/app/src/main/res', `mipmap-${d}`, 'ic_launcher_round.png'));
  copyFileSync(out('android', `mipmap-${d}`, 'ic_stat_swavo.png'), appOut('android/app/src/main/res', `mipmap-${d}`, 'ic_stat_swavo.png'));
  copyFileSync(out('android', `mipmap-${d}`, 'ic_stat_swavo.png'), appOut('android/app/src/main/res', `drawable-${d}`, 'ic_stat_swavo.png'));
}

// Windows .ico
const icoSizes = [16, 24, 32, 48, 64, 128, 256];
const pngs = await Promise.all(icoSizes.map(async (s) => {
  const f = out('ico', `swavo-${s}.png`);
  await sharp(svg('swavo-app-icon.svg'), { density: 384 }).resize(s, s).png().toFile(f);
  return f;
}));
writeFileSync(out('swavo.ico'), await pngToIco(pngs));
rmSync(out('ico'), { recursive: true, force: true });

// Copy into the app bundles.
for (const n of ['swavo-wordmark-light', 'swavo-wordmark-dark', 'swavo-symbol-light', 'swavo-symbol-dark',
  'swavo-banner-light', 'swavo-banner-dark']) {
  copyFileSync(out('png', `${n}.png`), appOut('apple/Sources/SwavoUI/Resources', `${n}.png`));
}
copyFileSync(out('png', 'swavo-app-icon.png'), appOut('apple/Sources/SwavoUI/Resources/swavo-app-icon.png'));
copyFileSync(out('png', 'swavo-app-icon.png'), appOut('apple/Resources/iOS/Assets.xcassets/AppIcon.appiconset/AppIcon.png'));
copyFileSync(out('png', 'swavo-wordmark-light.png'), appOut('windows/src/Swavo.App/Assets/wordmark.png'));
copyFileSync(out('swavo.ico'), appOut('windows/src/Swavo.App/Assets/swavo.ico'));

console.log('brand assets rendered and copied');
