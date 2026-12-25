/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Every `npm run pack:*` command comes here (`node scripts/pack.js <target> [options]`), so they all
// take the same options the same way and check the Flutter web build they carry the same way
// (scripts/flutterWebBuildCheck.js). Options come after `--`, which npm passes on:
//
//   npm run pack:win                                # the desktop app: also pack:mac, pack:linux
//   npm run pack:server -- --arch arm64             # the headless Linux packages (scripts/packServer.js)
//   npm run pack:flutter-web -- --skip-build        # the Flutter web tarball (scripts/packFlutterWeb.js)
//   npm run pack:win -- --allow-stale-flutter-web   # pack a Flutter web build behind the code
//
// - An option a target does not take stops with the ones it does, rather than being ignored, so a
//   mistyped one is not mistaken for having worked.
// - The Flutter check runs before any building, so a stale build stops the pack at once. Only
//   pack:flutter-web without --skip-build skips it, since it builds the Flutter web build fresh.
// - The desktop packages run electron-builder from here rather than from the npm script, because
//   an option after `--` would otherwise reach electron-builder, which refuses options it does not
//   know. Its beforePack hook (scripts/electronPack.js) still fetches Caddy and writes the notices.
// - electron-builder runs with --publish never. On CI it otherwise uploads to the GitHub release
//   for the package.json version, replacing that release's files with whatever this run built.
//   The workflow attaches files to a release itself, and only for a tag.
// - The portable Windows version is a zip made here, not by electron-builder, because its zip puts
//   the program's files at the top of the archive. This one holds them in a `mytv-bin` folder, and
//   MyTV keeps its data in a `mytv-data` folder beside it (`portableFolder` in electron/main.ts), so
//   upgrading is deleting `mytv-bin` and unpacking the new zip in its place. Windows' own tar.exe
//   writes it; Git's tar, which comes first on the path in a Git Bash shell, cannot write a zip.
//   The zip carries no shortcut to the program: MyTV writes one beside `mytv-bin` when it starts
//   (electron/portableShortcut.ts).

import { spawnSync } from "node:child_process";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { checkFlutterWebBuild } from "./flutterWebBuildCheck.js";
import { spawnTool } from "./spawnTool.js";

const repoRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");

const COMMON = {
  "skip-build": "package what is already built, without building it again",
  "allow-stale-flutter-web": "pack the Flutter web build even if it is behind the code",
};

const TARGETS = {
  win: { options: COMMON },
  mac: { options: COMMON },
  linux: { options: COMMON },
  server: {
    options: { ...COMMON, arch: "x64 or arm64: pack only that architecture" },
    takesValue: ["arch"],
    platform: "linux",
  },
  "flutter-web": { options: COMMON },
};

function usage(target) {
  const { options, takesValue = [] } = TARGETS[target];
  const names = Object.keys(options).map(
    (name) => `--${name}${takesValue.includes(name) ? " <value>" : ""}`,
  );
  const width = Math.max(...names.map((name) => name.length));
  const lines = Object.values(options).map((text, i) => `  ${names[i].padEnd(width)}  ${text}`);
  return `npm run pack:${target} takes:\n${lines.join("\n")}\nPut them after --, as in: npm run pack:${target} -- --skip-build`;
}

export function parseOptions(target, args) {
  const spec = TARGETS[target];
  const options = {};
  for (let i = 0; i < args.length; i++) {
    const name = args[i].startsWith("--") ? args[i].slice(2) : null;
    if (!name || !(name in spec.options)) {
      throw new Error(`pack:${target} does not take ${args[i]}.\n${usage(target)}`);
    }
    if (spec.takesValue?.includes(name)) {
      const value = args[++i];
      if (value === undefined || value.startsWith("--")) {
        throw new Error(`--${name} needs a value.\n${usage(target)}`);
      }
      options[name] = value;
    } else {
      options[name] = true;
    }
  }
  return options;
}

function run(command, args) {
  const result = spawnTool(command, args, { cwd: repoRoot, stdio: "inherit" });
  if (result.status !== 0) throw new Error(`${command} ${args.join(" ")} failed.`);
}

async function main() {
  const [target, ...args] = process.argv.slice(2);
  if (!TARGETS[target]) {
    throw new Error(
      `Pack what? One of: ${Object.keys(TARGETS)
        .map((name) => `pack:${name}`)
        .join(", ")}.`,
    );
  }
  const options = parseOptions(target, args);
  const skipBuild = Boolean(options["skip-build"]);
  const platform = TARGETS[target].platform;
  if (platform && process.platform !== platform) {
    throw new Error(`Build pack:${target} on ${platform === "linux" ? "Linux" : platform}.`);
  }

  if (target !== "flutter-web" || skipBuild) {
    checkFlutterWebBuild(repoRoot, {
      allowStale: Boolean(options["allow-stale-flutter-web"]),
      rebuild:
        target === "flutter-web"
          ? "npm run pack:flutter-web without --skip-build"
          : "npm run build:flutter-web",
      packAnyway: `npm run pack:${target} -- ${[...args, "--allow-stale-flutter-web"].join(" ")}`,
    });
  }

  if (target === "flutter-web") {
    if (!skipBuild) run("npm", ["run", "build:flutter-web"]);
    const { packFlutterWeb } = await import("./packFlutterWeb.js");
    packFlutterWeb();
  } else if (target === "server") {
    const { packServer } = await import("./packServer.js");
    await packServer({ arch: options.arch, skipBuild });
  } else {
    if (!skipBuild) run("npm", ["run", "build"]);
    for (const file of ["dist/index.html", "dist-electron/main.js"]) {
      if (!fs.existsSync(path.join(repoRoot, file))) {
        throw new Error(`${file} not found. Build it, or run without --skip-build.`);
      }
    }
    run("npx", ["electron-builder", `--${target}`, "--publish", "never"]);
    if (target === "win") packPortableZip();
  }
}

const PORTABLE_PROGRAM_FOLDER = "mytv-bin";

function packPortableZip() {
  const release = path.join(repoRoot, "release");
  const unpacked = path.join(release, "win-unpacked");
  if (!fs.existsSync(path.join(unpacked, "MyTV.exe"))) {
    throw new Error(`${unpacked} has no MyTV.exe, so there is nothing to put in the portable zip.`);
  }
  const { version } = JSON.parse(fs.readFileSync(path.join(repoRoot, "package.json"), "utf8"));
  const zipFile = path.join(release, `MyTV-${version}-Windows-x64-Portable.zip`);
  const stage = path.join(release, "portable-zip");
  fs.rmSync(stage, { recursive: true, force: true });
  fs.rmSync(zipFile, { force: true });
  fs.cpSync(unpacked, path.join(stage, PORTABLE_PROGRAM_FOLDER), { recursive: true });
  // Real executables, so plain spawnSync rather than spawnTool (scripts/spawnTool.js).
  const result =
    process.platform === "win32"
      ? spawnSync(
          path.join(process.env.SystemRoot || "C:\\Windows", "System32", "tar.exe"),
          ["-a", "-c", "-f", zipFile, PORTABLE_PROGRAM_FOLDER],
          { cwd: stage, stdio: "inherit" },
        )
      : spawnSync("zip", ["-r", "-q", zipFile, PORTABLE_PROGRAM_FOLDER], {
          cwd: stage,
          stdio: "inherit",
        });
  fs.rmSync(stage, { recursive: true, force: true });
  if (result.status !== 0) throw new Error(`Making ${zipFile} failed.`);
  console.log(`Wrote ${path.relative(repoRoot, zipFile)}`);
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  main().catch((err) => {
    console.error(`❌ ${err.message}`);
    process.exit(1);
  });
}
