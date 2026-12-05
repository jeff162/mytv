/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Writes scripts/caddy-notices.txt, the licenses of everything compiled into the Caddy that MyTV's
// packages carry (`npm run gen:caddy-notices`). Run when CADDY_VERSION in scripts/fetchCaddy.js
// changes, and commit the result.
//
// - Go compiles a program's dependencies into its one executable, so Caddy's binary carries ~150
//   modules, and most of their licenses (MIT, BSD, Apache) require their notice to go with every
//   copy. Caddy's release ships only its own LICENSE.
// - The module list is the union of the SBOMs Caddy publishes beside each release file, one per
//   platform, since a platform can pull in modules the others do not.
// - Each module's license text comes from its source as the Go module proxy serves it: the license
//   files at the root of the module's zip. A module with none takes one from
//   `scripts/license-texts/`, as npm packages do (scripts/thirdPartyNotices.js), and the run fails
//   while one has neither. Go's standard library is compiled in too, and its text is supplied
//   there as `stdlib.txt`.
// - Generated once per version and committed, rather than at each package build, because it
//   downloads every module's source (a few hundred MB, kept under build/caddy/modules/ to make a
//   second run quick).

import { execFileSync } from "node:child_process";
import fs from "node:fs";
import path from "node:path";
import {
  CADDY_BUILD_DIR,
  CADDY_NOTICES_FILE,
  CADDY_VERSION,
  caddyAssets,
  caddyReleaseUrl,
} from "./fetchCaddy.js";
import {
  LICENSE_FILE,
  missingTextError,
  renderNotices,
  suppliedText,
} from "./thirdPartyNotices.js";

const PARALLEL_DOWNLOADS = 8;
const moduleCache = path.join(CADDY_BUILD_DIR, "modules");

async function download(url) {
  const response = await fetch(url);
  if (!response.ok) throw new Error(`Downloading ${url} failed: HTTP ${response.status}.`);
  return Buffer.from(await response.arrayBuffer());
}

// The module proxy's case encoding: each capital letter becomes `!` and its lower case.
const escapeForProxy = (value) => value.replace(/[A-Z]/g, (c) => `!${c.toLowerCase()}`);

// Every Go module in any platform's build, except Caddy's build wrapper (the main module, whose
// license is Caddy's own, carried as github.com/caddyserver/caddy/v2).
async function modules() {
  const found = new Map();
  for (const asset of caddyAssets()) {
    const sbomName = asset.replace(/\.(tar\.gz|zip)$/, ".sbom");
    const sbom = JSON.parse((await download(caddyReleaseUrl(sbomName))).toString("utf8"));
    const main = sbom.components.find((c) =>
      c.properties?.some((p) => p.name === "syft:metadata:mainModule" && p.value === c.name),
    )?.name;
    for (const c of sbom.components) {
      if (!c.purl?.startsWith("pkg:golang/") || c.name === main) continue;
      found.set(`${c.name}@${c.version}`, { name: c.name, version: c.version });
    }
  }
  return [...found.values()];
}

async function moduleZip({ name, version }) {
  const file = path.join(
    moduleCache,
    `${escapeForProxy(name).replaceAll("/", "__")}@${version}.zip`,
  );
  if (!fs.existsSync(file)) {
    const url = `https://proxy.golang.org/${escapeForProxy(name)}/@v/${escapeForProxy(version)}.zip`;
    const data = await download(url);
    fs.mkdirSync(moduleCache, { recursive: true });
    fs.writeFileSync(`${file}.part`, data);
    fs.renameSync(`${file}.part`, file);
  }
  return file;
}

// The license files at the root of a module's zip, whose entries are `<module>@<version>/<path>`.
function licenseTexts(zip, { name, version }) {
  const prefix = `${name}@${version}/`;
  const entries = execFileSync("unzip", ["-Z1", zip], { encoding: "utf8", maxBuffer: 1 << 28 })
    .split("\n")
    .filter((entry) => entry.startsWith(prefix))
    .map((entry) => entry.slice(prefix.length))
    .filter((rest) => rest && !rest.includes("/") && LICENSE_FILE.test(rest))
    .sort();
  return entries.map((fileName) => ({
    name: fileName,
    text: execFileSync("unzip", ["-p", zip, prefix + fileName], {
      encoding: "utf8",
      maxBuffer: 1 << 26,
    }).trim(),
  }));
}

async function entryFor(module) {
  const source = `https://pkg.go.dev/${module.name}@${module.version}`;
  let texts = [];
  if (module.name === "stdlib") {
    // Not a module the proxy serves; its text is supplied.
  } else {
    texts = licenseTexts(await moduleZip(module), module);
  }
  const supplied = texts.length ? null : suppliedText(module.name);
  if (supplied) texts.push({ name: "supplied license text", text: supplied });
  return {
    name: module.name === "stdlib" ? "Go standard library" : module.name,
    version: module.version,
    license: "",
    source: module.name === "stdlib" ? "https://go.dev/" : source,
    texts,
  };
}

const list = await modules();
console.log(`Caddy ${CADDY_VERSION}: ${list.length} modules`);
const entries = [];
for (let at = 0; at < list.length; at += PARALLEL_DOWNLOADS) {
  entries.push(...(await Promise.all(list.slice(at, at + PARALLEL_DOWNLOADS).map(entryFor))));
}
const error = missingTextError(entries, "Go module(s) in Caddy");
if (error) {
  console.error(`❌ ${error}`);
  process.exit(1);
}
fs.writeFileSync(
  CADDY_NOTICES_FILE,
  renderNotices(
    `Third-party software in Caddy ${CADDY_VERSION}, the HTTPS server MyTV runs.`,
    entries,
  ),
);
console.log(`Wrote ${path.relative(process.cwd(), CADDY_NOTICES_FILE)}`);
