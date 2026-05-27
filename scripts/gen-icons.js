// Derive the PWA and Windows icon set from the single source icon at
// build/icon.png. Electron-builder uses:
//   - build/icon.png directly for Linux .deb/.AppImage builds and as
//     the macOS source (it derives the .icns at pack time).
//   - build/icon.ico if it exists for Windows builds — that's what
//     this script generates. Without it, electron-builder auto-
//     derives a .ico with generic downsampling, which makes
//     detail-heavy icons look mushy at 16/24/32 px in the taskbar.
//
// Sharp gives us lanczos3 resampling plus a small sharpen pass that
// preserves more edge detail than electron-builder's default.
// png-to-ico packs the per-size PNG buffers into a single .ico file.
// The PWA pieces (public/icon-192.png, public/icon-512.png) come from
// the same source.
//
// Run via `npm run gen-icons` after editing build/icon.png.

import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import sharp from 'sharp';
import pngToIco from 'png-to-ico';

// `fileURLToPath` handles the Windows quirk where `new URL(...).pathname`
// returns `/C:/...` (leading slash + drive letter) and path.resolve then
// prepends cwd → `C:\C:\...`. The native helper produces the correct
// platform path on both Windows and POSIX systems.
const PROJECT_ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const SOURCE = path.join(PROJECT_ROOT, 'build', 'icon.png');
// Optional simplified variant for the smallest .ico entries (16/24/32 px).
// At those sizes the full source loses all detail to mush; a simplified
// version (TV silhouette + antennas, flat colors, no waveform / glow)
// reads much better in the Windows taskbar. If this file isn't present
// the script falls back to using the main source for every size.
const SMALL_SOURCE = path.join(PROJECT_ROOT, 'build', 'icon-small.png');

// PNG outputs for the PWA manifest. These render at large sizes
// (home-screen icon, install splash) so resampling is straightforward.
const PWA_TARGETS = [
  { size: 192, out: 'public/icon-192.png' },
  { size: 512, out: 'public/icon-512.png' },
];

// Sizes embedded in build/icon.ico. Entries ≤ SMALL_THRESHOLD use
// `icon-small.png` when it exists; everything else uses `icon.png`.
const ICO_SIZES = [16, 24, 32, 48, 64, 128, 256];
const SMALL_THRESHOLD =48;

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

// Resample a given source PNG to a target size with the best-quality
// settings we have. Lanczos3 preserves more high-frequency detail
// than the default `cubic` / `mitchell` kernels, and a small sharpen
// pass recovers some of the edges that downscaling softens.
async function resample(sourcePath, size) {
  return sharp(sourcePath)
    .resize(size, size, {
      fit: 'contain',
      kernel: 'lanczos3',
      background: { r: 0, g: 0, b: 0, alpha: 0 },
    })
    .sharpen({ sigma: 0.5 })
    .png()
    .toBuffer();
}

const smallSourceExists = fs.existsSync(SMALL_SOURCE);
if (smallSourceExists) {
  console.log(`[gen-icons] Using build/icon-small.png for ICO sizes ≤ ${SMALL_THRESHOLD} px`);
} else {
  console.log(`[gen-icons] No build/icon-small.png; using build/icon.png at every ICO size`);
}

// --- PWA PNGs (always from the full source — these sizes don't need simplification) ---
for (const { size, out } of PWA_TARGETS) {
  const outPath = path.join(PROJECT_ROOT, out);
  const buffer = await resample(SOURCE, size);
  fs.writeFileSync(outPath, buffer);
  console.log(`[gen-icons] Wrote ${out} (${size}x${size})`);
}

// --- Windows ICO (multi-resolution) ---
const icoBuffers = await Promise.all(
  ICO_SIZES.map((size) =>
    resample(smallSourceExists && size <= SMALL_THRESHOLD ? SMALL_SOURCE : SOURCE, size),
  ),
);
const icoData = await pngToIco(icoBuffers);
const icoPath = path.join(PROJECT_ROOT, 'build', 'icon.ico');
fs.writeFileSync(icoPath, icoData);
console.log(`[gen-icons] Wrote build/icon.ico (${ICO_SIZES.join(', ')} px)`);
