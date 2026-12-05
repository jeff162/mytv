/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// The license text of every third-party package MyTV ships. Most of those licenses (MIT, BSD, ISC,
// Apache) require their notice to travel with every copy, and each build is a copy.
//
// - Bundled code (the web app, its service worker, the Electron main process): `createNotices` makes
//   a Vite plugin that writes `third-party-licenses.txt` into the build, listing the packages whose
//   modules actually reached the bundle. It works from the bundle rather than package.json because
//   what is conveyed decides the obligation: a dev dependency never reaches a user, and a bundled
//   package pulls in others that no manifest here names. Minification strips the comments that
//   would have carried their notices, so without this file the bundle ships none.
// - The server's dependencies, which are not bundled: electron-builder copies the production
//   dependency tree into the package as `node_modules` (and scripts/packServer.js into the headless
//   Linux packages), and `installedEntries` walks that tree.
//
// A package that ships no license file takes one from `scripts/license-texts/<name>.txt` (each `/`
// in the name becomes `__`), whose leading `#` lines say where the text came from. One with neither
// fails the build rather than being left out: a package missing here is one the build is out of
// compliance with, and nothing else would say so.

import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const scriptsDir = path.dirname(fileURLToPath(import.meta.url));
const repoRoot = path.resolve(scriptsDir, "..");
const supplementDir = path.join(scriptsDir, "license-texts");

export const LICENSE_FILE = /^(licen[cs]e|copying|notice)([-._].*)?$/i;

export const RULE = "-".repeat(78);

/** The file each build's notices are written to, at the root of its output folder. */
export const NOTICES_FILE = "third-party-licenses.txt";

// The package directory a bundled module belongs to, or null for MyTV's own source. Resolved from
// the last `node_modules` segment, so a package nested inside another's resolves to itself. A virtual
// module the bundler injects (`\0vite/preload-helper.js`, `\0rolldown/runtime.js`) is that tool's own
// code shipped in the bundle, so it counts as the package its first segment names.
function packageDirOf(moduleId) {
  const file = moduleId.replace(/^\0/, "").split("?")[0];
  const parts = file.split(/[\\/]/);
  const at = parts.lastIndexOf("node_modules");
  if (at === -1 && moduleId.startsWith("\0")) {
    const dir = path.join(repoRoot, "node_modules", parts[0]);
    return fs.existsSync(path.join(dir, "package.json")) ? dir : null;
  }
  if (at === -1 || at + 1 >= parts.length) return null;
  const nameParts = parts[at + 1].startsWith("@") ? 2 : 1;
  return parts.slice(0, at + 1 + nameParts).join(path.sep);
}

function readManifest(dir) {
  return JSON.parse(fs.readFileSync(path.join(dir, "package.json"), "utf8"));
}

function licenseOf(manifest) {
  const value = manifest.license ?? manifest.licenses;
  if (typeof value === "string") return value;
  if (Array.isArray(value)) {
    return value
      .map((v) => (typeof v === "string" ? v : v?.type))
      .filter(Boolean)
      .join(" OR ");
  }
  return value?.type || "";
}

function sourceOf(manifest) {
  const repo =
    typeof manifest.repository === "string" ? manifest.repository : manifest.repository?.url;
  return manifest.homepage || repo || `https://www.npmjs.com/package/${manifest.name}`;
}

// A supplied license text's leading `#` block says where the text came from, and is kept in the
// output so a reader can check it.
function readSupplement(file) {
  const lines = fs.readFileSync(file, "utf8").split("\n");
  const at = lines.findIndex((line) => !line.startsWith("#"));
  const end = at === -1 ? lines.length : at;
  const header = lines
    .slice(0, end)
    .map((line) => line.replace(/^# ?/, ""))
    .join("\n")
    .trim();
  return `${header}\n\n${lines.slice(end).join("\n").trim()}`;
}

/** The supplied license text for a package from `scripts/license-texts/`, or null when there is none. */
export function suppliedText(name) {
  const file = path.join(supplementDir, `${name.replaceAll("/", "__")}.txt`);
  return fs.existsSync(file) ? readSupplement(file) : null;
}

function packageEntry(dir) {
  const manifest = readManifest(dir);
  const texts = fs
    .readdirSync(dir)
    .filter((name) => LICENSE_FILE.test(name) && fs.statSync(path.join(dir, name)).isFile())
    .sort()
    .map((name) => ({ name, text: fs.readFileSync(path.join(dir, name), "utf8").trim() }));
  const supplied = texts.length ? null : suppliedText(manifest.name);
  if (supplied) texts.push({ name: "supplied license text", text: supplied });
  return {
    name: manifest.name,
    version: manifest.version,
    license: licenseOf(manifest),
    source: sourceOf(manifest),
    texts,
  };
}

/** The error for packages without license text, or null when every package has some. */
export function missingTextError(entries, where) {
  const without = entries.filter((e) => !e.texts.length);
  if (!without.length) return null;
  const names = without.map((e) => `${e.name} (${e.license || "no license declared"})`).join(", ");
  return (
    `${where} ship no license text: ${names}. Add the upstream text as ` +
    "scripts/license-texts/<name>.txt, with a leading # line saying where it came from."
  );
}

/** One section of notices: a title line, then every entry with its license text. */
export function renderNotices(title, entries) {
  const seen = new Set();
  const unique = entries
    .filter((e) => !seen.has(`${e.name}@${e.version}`) && seen.add(`${e.name}@${e.version}`))
    .sort((a, b) => a.name.localeCompare(b.name) || a.version.localeCompare(b.version));
  const out = [title];
  if (!unique.length) out.push("", "No third-party packages.");
  for (const e of unique) {
    out.push("", RULE, `${e.name} ${e.version}`);
    if (e.license) out.push(`License: ${e.license}`);
    out.push(`Source: ${e.source}`);
    for (const t of e.texts) {
      out.push("", ...(e.texts.length > 1 ? [`[${t.name}]`] : []), t.text);
    }
  }
  return `${out.join("\n")}\n`;
}

/**
 * Notices for one output directory. Call the returned function once per build that writes into it
 * (vite-plugin-pwa's service worker build needs its own plugin instance): each build adds the
 * packages it bundled and rewrites the file, so whichever build runs last writes all of them.
 *
 * @param {{ title: string, fileName?: string }} options
 * @returns {() => import("vite").Plugin}
 */
export function createNotices({ title, fileName = NOTICES_FILE }) {
  const dirs = new Set();
  return () => ({
    name: "third-party-notices",
    apply: "build",
    generateBundle(_options, bundle) {
      for (const output of Object.values(bundle)) {
        if (output.type !== "chunk") continue;
        for (const id of Object.keys(output.modules)) {
          const dir = packageDirOf(id);
          if (dir) dirs.add(dir);
        }
      }
      const entries = [...dirs].map(packageEntry);
      const error = missingTextError(entries, "Bundled package(s)");
      if (error) this.error(error);
      this.emitFile({ type: "asset", fileName, source: renderNotices(title, entries) });
    },
  });
}

// Where Node would resolve `name` from a package in `fromDir`: the nearest `node_modules/<name>` at
// or above it, stopping at the repository root.
function resolvePackageDir(name, fromDir) {
  for (let dir = fromDir; ; dir = path.dirname(dir)) {
    const candidate = path.join(dir, "node_modules", name);
    if (fs.existsSync(path.join(candidate, "package.json"))) return candidate;
    if (dir === repoRoot || path.dirname(dir) === dir) return null;
  }
}

/**
 * The folder of every package in the production dependency tree, as electron-builder copies it: the
 * root's `dependencies`, and each package's `dependencies` and installed `optionalDependencies`,
 * followed the way Node resolves them. A missing required dependency throws, since a package built
 * from a broken install would not run anyway. The headless Linux packages copy exactly these
 * (scripts/packServer.js), so what they ship and what their notices list cannot differ.
 */
export function installedPackageDirs() {
  const seen = new Map();
  const visit = (dir, isRoot) => {
    const manifest = readManifest(dir);
    const required = Object.keys(manifest.dependencies ?? {});
    const optional = new Set(Object.keys(manifest.optionalDependencies ?? {}));
    for (const name of new Set([...required, ...optional])) {
      const found = resolvePackageDir(name, dir);
      if (!found) {
        if (optional.has(name)) continue;
        throw new Error(
          `${name}, a dependency of ${isRoot ? "MyTV" : manifest.name}, is not installed`,
        );
      }
      if (seen.has(found)) continue;
      seen.set(found, null);
      visit(found, false);
    }
  };
  visit(repoRoot, true);
  return [...seen.keys()];
}

/** The notices entry of every package `installedPackageDirs` finds. */
export function installedEntries() {
  return installedPackageDirs().map(packageEntry);
}

/**
 * One package's whole notices file: the introduction, then each section (already rendered),
 * divided by a double rule.
 */
export function combineNotices(introduction, sections) {
  const separator = `\n\n${RULE}\n${RULE}\n\n`;
  return (
    "Third-party licenses\n\n" +
    introduction.trim() +
    separator +
    sections.map((section) => section.trim()).join(separator) +
    "\n"
  );
}
