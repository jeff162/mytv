/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Gives every Electron package one file of third-party notices, `THIRD-PARTY-NOTICES.txt`, from
// the electron-builder hooks (scripts/electronPack.js).
//
// - `writePackageNotices`, before packing, folds the notices the Vite build wrote for the web app
//   and the main process together with the server's installed dependencies and Caddy's, into
//   `dist-electron/`, so it is packed into the app with the rest of that folder.
// - `placeAndCheckPackageNotices`, after packing, also copies it, with MyTV's `LICENSE`, beside
//   Electron's own license files: someone whose download will not start still received a copy and
//   is still owed its licenses, and license scanners look there rather than in the asar. Copied
//   here rather than through `extraFiles`, because electron-builder leaves a file that `extraFiles`
//   names out of the asar, and because on macOS Electron's license files sit in
//   `Contents/Resources`, where `extraFiles` cannot put them.
// - It then fails the build when the asar holds a package the notices do not list. The server list
//   is walked from package.json the way electron-builder collects it, so nothing else would notice
//   the day the two disagree.
//
// Electron and Chromium carry their own license files, which electron-builder adds, and the Flutter
// web build carries `assets/NOTICES`, so neither is repeated here.

import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import asar from "@electron/asar";
import { CADDY_NOTICES_FILE } from "./fetchCaddy.js";
import {
  NOTICES_FILE,
  combineNotices,
  installedEntries,
  missingTextError,
  renderNotices,
} from "./thirdPartyNotices.js";

const repoRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const outFile = path.join(repoRoot, "dist-electron", "THIRD-PARTY-NOTICES.txt");

// Written by the Vite build (`createNotices` in vite.config.ts).
const bundledNotices = [
  path.join(repoRoot, "dist", NOTICES_FILE),
  path.join(repoRoot, "dist-electron", NOTICES_FILE),
];

export function writePackageNotices() {
  const missingBuild = bundledNotices.filter((file) => !fs.existsSync(file));
  if (missingBuild.length) {
    throw new Error(`Run \`vite build\` before packaging: ${missingBuild.join(", ")} not found.`);
  }
  const server = installedEntries();
  const error = missingTextError(server, "Server package(s)");
  if (error) throw new Error(error);

  const sections = [
    ...bundledNotices.map((file) => fs.readFileSync(file, "utf8")),
    renderNotices("Third-party software in the MyTV server.", server),
    fs.readFileSync(CADDY_NOTICES_FILE, "utf8"),
  ];
  const text = combineNotices(
    "MyTV is licensed under the PolyForm Noncommercial License 1.0.0; the full text is in\n" +
      "LICENSE.txt. This file covers the other software packaged in this build, except Electron and\n" +
      "Chromium, whose license files are packaged beside it, and the Flutter web app, which carries\n" +
      "its own in assets/NOTICES.",
    sections,
  );
  fs.writeFileSync(outFile, text);
}

// A package's root `package.json` in the asar, at any depth of nesting.
const PACKAGE_MANIFEST = /^(\/node_modules\/(@[^/]+\/)?[^/@][^/]*)+\/package\.json$/;

export function placeAndCheckPackageNotices(context) {
  const resourcesDir = context.packager.getResourcesDir(context.appOutDir);
  // Where electron-builder puts LICENSE.electron.txt (retainElectronLicenseFiles in app-builder-lib).
  const besideElectron =
    context.electronPlatformName === "darwin" || context.electronPlatformName === "mas"
      ? resourcesDir
      : context.appOutDir;
  fs.copyFileSync(outFile, path.join(besideElectron, "THIRD-PARTY-NOTICES.txt"));
  fs.copyFileSync(path.join(repoRoot, "LICENSE"), path.join(besideElectron, "LICENSE.txt"));

  const archive = path.join(resourcesDir, "app.asar");
  const listed = new Set(installedEntries().map((e) => `${e.name}@${e.version}`));
  const packed = asar
    .listPackage(archive, { isPack: false })
    // Listed with the platform's separator, and read back the same way.
    .filter((file) => PACKAGE_MANIFEST.test(file.replaceAll("\\", "/")))
    .map((file) => {
      const manifest = JSON.parse(asar.extractFile(archive, file.slice(1)).toString("utf8"));
      return `${manifest.name}@${manifest.version}`;
    });
  const unlisted = [...new Set(packed)].filter((id) => !listed.has(id)).sort();
  if (unlisted.length) {
    throw new Error(
      `app.asar holds package(s) THIRD-PARTY-NOTICES.txt does not list: ${unlisted.join(", ")}. ` +
        "Make installedEntries in scripts/thirdPartyNotices.js collect what electron-builder packs.",
    );
  }
}
