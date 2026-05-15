// Derive the PWA icon set from the single source icon at
// build/icon.png. Electron-builder uses build/icon.png directly
// (it auto-derives .icns/.ico from a 1024x1024 source during pack),
// so this script only produces the resized PNGs that the PWA
// manifest needs. Run via `npm run gen-icons` after editing the
// source.

import fs from 'node:fs';
import path from 'node:path';
import sharp from 'sharp';

const PROJECT_ROOT = path.resolve(path.dirname(new URL(import.meta.url).pathname), '..');
const SOURCE = path.join(PROJECT_ROOT, 'build', 'icon.png');
const TARGETS = [
  { size: 192, out: 'public/icon-192.png' },
  { size: 512, out: 'public/icon-512.png' },
];

if (!fs.existsSync(SOURCE)) {
  console.error(`[gen-icons] Source not found: ${SOURCE}`);
  console.error(`Save your 1024x1024 PNG to build/icon.png and rerun.`);
  process.exit(1);
}

const sourceMeta = await sharp(SOURCE).metadata();
if (sourceMeta.width < 512 || sourceMeta.height < 512) {
  console.warn(
    `[gen-icons] Source is ${sourceMeta.width}x${sourceMeta.height}; recommended is at least 1024x1024 ` +
    `so the larger PWA size doesn't have to upscale. Proceeding anyway.`,
  );
}

for (const { size, out } of TARGETS) {
  const outPath = path.join(PROJECT_ROOT, out);
  await sharp(SOURCE)
    .resize(size, size, { fit: 'contain', background: { r: 0, g: 0, b: 0, alpha: 0 } })
    .png()
    .toFile(outPath);
  console.log(`[gen-icons] Wrote ${out} (${size}x${size})`);
}
