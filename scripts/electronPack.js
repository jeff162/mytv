/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// electron-builder's hooks (`beforePack` and `afterPack` in package.json), run once for each
// platform and architecture a build packs.
//
// - Before packing, it fetches Caddy for the package's own platform and architecture into
//   `build/caddy/electron/`, which `extraResources` copies to the package's `caddy/` folder, where
//   the main process finds it (electron/main.ts). electron-builder's `${platform}` macro is the
//   build machine's platform rather than the package's, so the folder is the same for every
//   package and filled here, where the package's platform is known.
// - The notices are written before packing and placed and checked after it
//   (scripts/packageNotices.js).

import fs from "node:fs";
import path from "node:path";
import { CADDY_BUILD_DIR, fetchCaddy } from "./fetchCaddy.js";
import { placeAndCheckPackageNotices, writePackageNotices } from "./packageNotices.js";

const PACKAGED_CADDY_DIR = path.join(CADDY_BUILD_DIR, "electron");
// electron-builder's Arch enum (builder-util), in Node's names, for the architectures Caddy has.
const ARCHES = { 1: "x64", 3: "arm64" };

export async function beforePack(context) {
  const fetched = await fetchCaddy(context.electronPlatformName, ARCHES[context.arch]);
  fs.rmSync(PACKAGED_CADDY_DIR, { recursive: true, force: true });
  fs.cpSync(fetched, PACKAGED_CADDY_DIR, { recursive: true });
  writePackageNotices();
}

export async function afterPack(context) {
  placeAndCheckPackageNotices(context);
}
