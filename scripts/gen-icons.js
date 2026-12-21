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

import crypto from "node:crypto";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import sharp from "sharp";
import pngToIco from "png-to-ico";

// `fileURLToPath` handles the Windows quirk where `new URL(...).pathname`
// returns `/C:/...` (leading slash + drive letter) and path.resolve then
// prepends cwd → `C:\C:\...`. The native helper produces the correct
// platform path on both Windows and POSIX systems.
const PROJECT_ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const SOURCE = path.join(PROJECT_ROOT, "build", "icon.png");
// Optional simplified variant for the smallest .ico entries (16/24/32 px).
// At those sizes the full source loses all detail to mush; a simplified
// version (TV silhouette + antennas, flat colors, no waveform / glow)
// reads much better in the Windows taskbar. If this file isn't present
// the script falls back to using the main source for every size.
const SMALL_SOURCE = path.join(PROJECT_ROOT, "build", "icon-small.png");

// PNG outputs for the PWA manifest. These render at large sizes
// (home-screen icon, install splash) so resampling is straightforward.
const PWA_TARGETS = [
  { size: 192, out: "public/icon-192.png" },
  { size: 512, out: "public/icon-512.png" },
];

// Sizes embedded in build/icon.ico. Entries ≤ SMALL_THRESHOLD use
// `icon-small.png` when it exists; everything else uses `icon.png`.
const ICO_SIZES = [16, 24, 32, 48, 64, 128, 256];
const SMALL_THRESHOLD = 48;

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
      fit: "contain",
      kernel: "lanczos3",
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
// Hashes capture the icon's content so we can append ?v=<hash> to the
// URLs in the manifest and index.html. The query string defeats the
// URL-keyed HTTP cache and the service worker's precache when the
// icon content actually changes, without renaming the file itself.
// Unchanged icons keep their hash → no spurious cache invalidation.
const iconHashes = {};
for (const { size, out } of PWA_TARGETS) {
  const outPath = path.join(PROJECT_ROOT, out);
  const buffer = await resample(SOURCE, size);
  fs.writeFileSync(outPath, buffer);
  iconHashes[size] = crypto.createHash("sha256").update(buffer).digest("hex").slice(0, 8);
  console.log(`[gen-icons] Wrote ${out} (${size}x${size}, hash=${iconHashes[size]})`);
}

// --- Windows ICO (multi-resolution) ---
const icoBuffers = await Promise.all(
  ICO_SIZES.map((size) =>
    resample(smallSourceExists && size <= SMALL_THRESHOLD ? SMALL_SOURCE : SOURCE, size),
  ),
);
const icoData = await pngToIco(icoBuffers);
const icoPath = path.join(PROJECT_ROOT, "build", "icon.ico");
fs.writeFileSync(icoPath, icoData);
console.log(`[gen-icons] Wrote build/icon.ico (${ICO_SIZES.join(", ")} px)`);

// --- Windows portable splash (build/portable-splash.bmp) ---
// The portable .exe unpacks the whole app to a temporary folder on every start, before any of
// MyTV's code runs, and shows nothing meanwhile, so a start looked like nothing was happening.
// electron-builder's `portable.splashImage` shows this image until then. Its colors are the
// control window's, so the splash hands over to a window that looks the same. It must be a
// bitmap, which sharp cannot write, so the pixels are written as a 24-bit BMP here.
const SPLASH_WIDTH = 400;
const SPLASH_HEIGHT = 300;
const SPLASH_ICON = 200;
const SPLASH_BACKGROUND = { r: 0x09, g: 0x09, b: 0x0b };
const splashText = Buffer.from(
  `<svg width="${SPLASH_WIDTH}" height="${SPLASH_HEIGHT}" xmlns="http://www.w3.org/2000/svg">` +
    `<text x="50%" y="265" text-anchor="middle" font-family="sans-serif" font-size="20" fill="#a1a1aa">Starting MyTV…</text>` +
    `</svg>`,
);
const splash = await sharp({
  create: {
    width: SPLASH_WIDTH,
    height: SPLASH_HEIGHT,
    channels: 3,
    background: SPLASH_BACKGROUND,
  },
})
  .composite([
    { input: await resample(SOURCE, SPLASH_ICON), top: 30, left: (SPLASH_WIDTH - SPLASH_ICON) / 2 },
    { input: splashText, top: 0, left: 0 },
  ])
  .removeAlpha()
  .raw()
  .toBuffer();

function bmp24(rgb, width, height) {
  const rowSize = Math.ceil((width * 3) / 4) * 4;
  const header = Buffer.alloc(54);
  header.write("BM", 0);
  header.writeUInt32LE(54 + rowSize * height, 2);
  header.writeUInt32LE(54, 10);
  header.writeUInt32LE(40, 14);
  header.writeInt32LE(width, 18);
  header.writeInt32LE(height, 22);
  header.writeUInt16LE(1, 26);
  header.writeUInt16LE(24, 28);
  header.writeUInt32LE(rowSize * height, 34);
  const pixels = Buffer.alloc(rowSize * height);
  // BMP rows run bottom to top, and each pixel is blue, green, red.
  for (let y = 0; y < height; y++) {
    const row = (height - 1 - y) * rowSize;
    for (let x = 0; x < width; x++) {
      const from = (y * width + x) * 3;
      pixels[row + x * 3] = rgb[from + 2];
      pixels[row + x * 3 + 1] = rgb[from + 1];
      pixels[row + x * 3 + 2] = rgb[from];
    }
  }
  return Buffer.concat([header, pixels]);
}

fs.writeFileSync(
  path.join(PROJECT_ROOT, "build", "portable-splash.bmp"),
  bmp24(splash, SPLASH_WIDTH, SPLASH_HEIGHT),
);
console.log(`[gen-icons] Wrote build/portable-splash.bmp (${SPLASH_WIDTH}x${SPLASH_HEIGHT})`);

// --- macOS menu bar icon (build/trayTemplate.png, @2x) ---
// The menu bar wants a "template" image: black on transparent, which macOS recolors for a light or
// dark menu bar. A colored icon there looks out of place and can vanish on a dark bar. This is the
// icon's silhouette with the screen cut out, so it still reads as a TV at 16 px. Electron picks the
// @2x file on a Retina display by its name.
const { data: iconPixels, info: iconInfo } = await sharp(SOURCE)
  .ensureAlpha()
  .raw()
  .toBuffer({ resolveWithObject: true });
const silhouette = Buffer.alloc(iconInfo.width * iconInfo.height * 4);
for (let i = 0; i < iconInfo.width * iconInfo.height; i++) {
  const [r, g, b, a] = iconPixels.subarray(i * 4, i * 4 + 4);
  const screen = g > r + 40 && b > r + 20;
  silhouette[i * 4 + 3] = a > 128 && !screen ? 255 : 0;
}
const trimmedSilhouette = await sharp(silhouette, {
  raw: { width: iconInfo.width, height: iconInfo.height, channels: 4 },
})
  .trim()
  .png()
  .toBuffer();
for (const [size, name] of [
  [16, "trayTemplate.png"],
  [32, "trayTemplate@2x.png"],
]) {
  await sharp(trimmedSilhouette)
    .resize(size, size, {
      fit: "contain",
      kernel: "lanczos3",
      background: { r: 0, g: 0, b: 0, alpha: 0 },
    })
    .png()
    .toFile(path.join(PROJECT_ROOT, "build", name));
  console.log(`[gen-icons] Wrote build/${name} (${size}x${size})`);
}

// --- Tray icons with the "devices can connect" badge ---
// The tray icon carries a dot in its lower right corner while other devices can connect (travel
// mode off; `updateTray` in electron/main.ts). On Windows it is the icon with a green dot; on macOS
// it is the template silhouette with a dot, which macOS colors like the rest, so a clear ring cuts
// the dot away from the TV and keeps it a separate shape. Drawn at 512 px and scaled down, so the
// dot's edge is smoothed like the icon's. Windows has the @1.5x size too, for 150% scaling.
const BADGE_CANVAS = 512;
const BADGE_RADIUS = 0.22 * BADGE_CANVAS;
const BADGE_GAP = 0.08 * BADGE_CANVAS;
async function badged(sourcePng, color) {
  const { data } = await sharp(sourcePng)
    .resize(BADGE_CANVAS, BADGE_CANVAS, {
      fit: "contain",
      kernel: "lanczos3",
      background: { r: 0, g: 0, b: 0, alpha: 0 },
    })
    .ensureAlpha()
    .raw()
    .toBuffer({ resolveWithObject: true });
  const centre = BADGE_CANVAS - BADGE_RADIUS;
  for (let y = 0; y < BADGE_CANVAS; y++) {
    for (let x = 0; x < BADGE_CANVAS; x++) {
      const distance = Math.hypot(x + 0.5 - centre, y + 0.5 - centre);
      const i = (y * BADGE_CANVAS + x) * 4;
      if (distance <= BADGE_RADIUS) {
        data[i] = color.r;
        data[i + 1] = color.g;
        data[i + 2] = color.b;
        data[i + 3] = 255;
      } else if (distance <= BADGE_RADIUS + BADGE_GAP) {
        data[i + 3] = 0;
      }
    }
  }
  return sharp(data, { raw: { width: BADGE_CANVAS, height: BADGE_CANVAS, channels: 4 } })
    .png()
    .toBuffer();
}
const badgedTargets = [
  [await badged(trimmedSilhouette, { r: 0, g: 0, b: 0 }), "trayConnectedTemplate", [1, 2]],
  [await badged(SOURCE, { r: 0x22, g: 0xc5, b: 0x5e }), "trayConnected", [1, 1.5, 2]],
];
for (const [image, base, scales] of badgedTargets) {
  for (const scale of scales) {
    const size = 16 * scale;
    const name = `${base}${scale === 1 ? "" : `@${scale}x`}.png`;
    await sharp(image)
      .resize(size, size, { kernel: "lanczos3" })
      .png()
      .toFile(path.join(PROJECT_ROOT, "build", name));
    console.log(`[gen-icons] Wrote build/${name} (${size}x${size})`);
  }
}

// --- Cache-bust the icon URLs in manifest.json and index.html ---
// On iOS / Safari, the PWA "Add to Home Screen" flow caches the
// fetched icon at the URL level. Without a content-keyed query
// string the same URL keeps serving the previously-cached bytes
// even after rebuild + reinstall. Hashing into ?v=<hash> means a
// changed icon also changes its URL, forcing a re-fetch. The fix
// is purely on the wire — the file on disk stays at /icon-NNN.png.

function rewriteManifest() {
  const manifestPath = path.join(PROJECT_ROOT, "public", "manifest.json");
  const manifest = JSON.parse(fs.readFileSync(manifestPath, "utf8"));
  let touched = false;
  for (const icon of manifest.icons || []) {
    const m = String(icon.src || "").match(/^\/icon-(\d+)\.png(\?.*)?$/);
    if (!m) continue;
    const size = parseInt(m[1], 10);
    const hash = iconHashes[size];
    if (!hash) continue;
    const next = `/icon-${size}.png?v=${hash}`;
    if (icon.src !== next) {
      icon.src = next;
      touched = true;
    }
  }
  if (touched) {
    fs.writeFileSync(manifestPath, JSON.stringify(manifest, null, 2) + "\n");
    console.log(`[gen-icons] Updated public/manifest.json`);
  } else {
    console.log(`[gen-icons] public/manifest.json already current`);
  }
}

function rewriteIndexHtml() {
  const indexPath = path.join(PROJECT_ROOT, "index.html");
  const before = fs.readFileSync(indexPath, "utf8");
  const after = before.replace(
    /(href|src)="\/icon-(\d+)\.png(\?[^"]*)?"/g,
    (match, attr, sizeStr) => {
      const hash = iconHashes[parseInt(sizeStr, 10)];
      return hash ? `${attr}="/icon-${sizeStr}.png?v=${hash}"` : match;
    },
  );
  if (after !== before) {
    fs.writeFileSync(indexPath, after);
    console.log(`[gen-icons] Updated index.html`);
  } else {
    console.log(`[gen-icons] index.html already current`);
  }
}

rewriteManifest();
rewriteIndexHtml();
