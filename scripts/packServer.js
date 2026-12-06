/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// `npm run pack:server`: builds the headless Linux packages of the household server, a tarball and
// a `.deb`, for x64 and arm64 (docs/architecture.md → "Headless Linux server packages").
//
//   npm run pack:server                          # both architectures
//   npm run pack:server -- --arch arm64          # only one: a Raspberry Pi's, here
//   npm run pack:server -- --skip-build          # package the builds already in dist/ and dist-server/
//
// It needs the Flutter web build in clients/flutter/build/web (`npm run build:flutter-web`, or the
// release workflow's), and builds the web app and the server bundle once, unless told not to, since
// they are the same for every architecture.
//
// - Both packages are made from one staging folder, the install as the tarball unpacks it; the
//   `.deb` puts that folder at /usr/lib/mytv.
// - Either architecture can be built on any Linux machine: Node and Caddy are fetched for the
//   target, and better-sqlite3 ships every platform's binary in its npm package, of which only the
//   target's is kept. Any other native binary in node_modules fails the build, since it would be
//   this machine's rather than the target's.
// - node_modules is copied from this checkout's, by the same walk that lists the packages in the
//   notices (installedPackageDirs), so what ships and what the notices list cannot differ.
// - The `.deb` needs the glibc its binaries were linked against, read from them rather than
//   written down, so an upgrade of Node or better-sqlite3 that needs a newer one says so.
// - The `.deb`'s unit comes from the generator `--systemd-unit` uses, so the two cannot disagree.
//
// Runs under tsx (see package.json) for that generator, which is TypeScript.

import { execFileSync, spawnSync } from "node:child_process";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

import { buildSystemdUnit } from "../server/systemdUnit.ts";
import { CADDY_NOTICES_FILE, fetchCaddy } from "./fetchCaddy.js";
import { NODE_VERSION, fetchNode } from "./fetchNode.js";
import {
  NOTICES_FILE,
  combineNotices,
  installedPackageDirs,
  missingTextError,
  installedEntries,
  renderNotices,
} from "./thirdPartyNotices.js";

const repoRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const pkg = JSON.parse(fs.readFileSync(path.join(repoRoot, "package.json"), "utf8"));
const DEB_ARCHES = { x64: "amd64", arm64: "arm64" };
const FLUTTER_WEB_DIR = path.join(repoRoot, "clients", "flutter", "build", "web");
const INSTALL_DIR = "/usr/lib/mytv";

function option(name) {
  const at = process.argv.indexOf(`--${name}`);
  return at === -1 ? undefined : process.argv[at + 1];
}

function run(command, args) {
  const result = spawnSync(command, args, { cwd: repoRoot, stdio: "inherit" });
  if (result.status !== 0) throw new Error(`${command} ${args.join(" ")} failed.`);
}

function requireFile(file, hint) {
  if (!fs.existsSync(file)) throw new Error(`${path.relative(repoRoot, file)} not found. ${hint}`);
}

// Copies the production dependency tree, each package without its own node_modules, which holds
// packages the walk reaches (and copies) separately or that are not needed.
function copyNodeModules(stageDir, arch) {
  const keptBinary = `prebuilds/linux-${arch}.node`;
  for (const dir of installedPackageDirs()) {
    const relative = path.relative(repoRoot, dir);
    const isSqlite = path.basename(dir) === "better-sqlite3";
    fs.cpSync(dir, path.join(stageDir, relative), {
      recursive: true,
      filter: (source) => {
        const inside = path.relative(dir, source).split(path.sep).join("/");
        if (inside === "node_modules" || inside.startsWith("node_modules/")) return false;
        // Its C sources and every other platform's binary, which the target never loads.
        if (isSqlite) {
          if (/^(deps|src|build)(\/|$)/.test(inside) || inside === "binding.gyp") return false;
          if (inside.startsWith("prebuilds/") && inside !== keptBinary) return false;
        }
        return true;
      },
    });
  }
  const native = [];
  const walk = (dir) => {
    for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
      const file = path.join(dir, entry.name);
      if (entry.isDirectory()) walk(file);
      else if (entry.name.endsWith(".node")) native.push(path.relative(stageDir, file));
    }
  };
  walk(path.join(stageDir, "node_modules"));
  const expected = path.join("node_modules", "better-sqlite3", ...keptBinary.split("/"));
  const unexpected = native.filter((file) => file !== expected);
  if (unexpected.length || !native.includes(expected)) {
    throw new Error(
      `node_modules should hold one native binary, ${expected}, but holds: ${native.join(", ") || "none"}. ` +
        "A native package needs its binary for the target architecture; teach copyNodeModules to pick it.",
    );
  }
}

function writeNotices(stageDir, nodeDir) {
  const server = installedEntries();
  const missing = missingTextError(server, "Server package(s)");
  if (missing) throw new Error(missing);
  const nodeLicense = fs.readFileSync(path.join(nodeDir, "LICENSE"), "utf8");
  const text = combineNotices(
    "MyTV is licensed under the PolyForm Noncommercial License 1.0.0; the full text is in\n" +
      "LICENSE. This file covers the other software in this package, except the Flutter web\n" +
      "app, which carries its own in flutter-web/assets/NOTICES.",
    [
      fs.readFileSync(path.join(repoRoot, "dist", NOTICES_FILE), "utf8"),
      fs.readFileSync(path.join(repoRoot, "dist-server", NOTICES_FILE), "utf8"),
      renderNotices("Third-party software in the MyTV server's node_modules.", server),
      fs.readFileSync(CADDY_NOTICES_FILE, "utf8"),
      `Node.js ${NODE_VERSION}, which runs the MyTV server.\n\n${nodeLicense}`,
    ],
  );
  fs.writeFileSync(path.join(stageDir, "THIRD-PARTY-NOTICES.txt"), text);
}

// The newest glibc symbol version any of the binaries needs, from their ELF version needs.
function requiredGlibc(files) {
  let newest = [0, 0];
  for (const file of files) {
    const out = execFileSync("readelf", ["-V", "--wide", file], {
      encoding: "utf8",
      maxBuffer: 64 * 1024 * 1024,
    });
    for (const [, major, minor] of out.matchAll(/Name: GLIBC_(\d+)\.(\d+)/g)) {
      const version = [Number(major), Number(minor)];
      if (version[0] > newest[0] || (version[0] === newest[0] && version[1] > newest[1])) {
        newest = version;
      }
    }
  }
  if (!newest[0]) throw new Error("readelf found no glibc version in the package's binaries.");
  return newest.join(".");
}

function readme(arch, glibc) {
  return `MyTV household server ${pkg.version} for Linux (${arch})

Needs 64-bit Linux with glibc ${glibc} or later, which \`ldd --version\` shows.

  bin/mytv --server             starts the server
  bin/mytv --systemd-unit       prints a systemd unit that starts it at boot
  bin/mytv --caddyfile          prints the config for a Caddy of your own

MyTV keeps its data and settings in ~/.local/share/mytv (or $XDG_DATA_HOME/mytv), so
upgrading is replacing this folder with the new one. Its settings go in .env in that
folder; .env.example here lists them.

The server runs the Caddy in caddy/ to give phones their HTTPS address. Set
RUN_BUNDLED_CADDY=false in .env to serve MyTV from a Caddy of your own instead.
`;
}

function buildDeb(stageDir, outDir, arch, glibc) {
  const debArch = DEB_ARCHES[arch];
  const debRoot = path.join(outDir, `deb-${arch}`);
  fs.rmSync(debRoot, { recursive: true, force: true });

  fs.cpSync(stageDir, path.join(debRoot, INSTALL_DIR), {
    recursive: true,
    // The tarball's README describes the tarball's layout.
    filter: (source) => source !== path.join(stageDir, "README.txt"),
  });
  fs.mkdirSync(path.join(debRoot, "usr/bin"), { recursive: true });
  fs.symlinkSync("../lib/mytv/bin/mytv", path.join(debRoot, "usr/bin/mytv"));

  const unitDir = path.join(debRoot, "usr/lib/systemd/system");
  fs.mkdirSync(unitDir, { recursive: true });
  fs.writeFileSync(
    path.join(unitDir, "mytv.service"),
    buildSystemdUnit({
      comment: [
        "MyTV's systemd unit, installed and enabled by the mytv-server package.",
        "Its settings are in /etc/mytv/mytv.env.",
      ],
      command: ["/usr/bin/mytv", "--server"],
      workingDirectory: "/var/lib/mytv",
      user: "mytv",
    }),
  );

  const controlDir = path.join(debRoot, "DEBIAN");
  fs.mkdirSync(controlDir);
  for (const script of ["postinst", "prerm", "postrm"]) {
    const target = path.join(controlDir, script);
    fs.copyFileSync(path.join(repoRoot, "scripts", "server-package", script), target);
    fs.chmodSync(target, 0o755);
  }
  const installedKb = execFileSync("du", ["-sk", "--exclude=DEBIAN", debRoot], {
    encoding: "utf8",
  }).split("\t")[0];
  fs.writeFileSync(
    path.join(controlDir, "control"),
    [
      "Package: mytv-server",
      `Version: ${pkg.version}`,
      `Architecture: ${debArch}`,
      `Maintainer: ${pkg.build.linux.maintainer}`,
      `Installed-Size: ${installedKb}`,
      `Depends: libc6 (>= ${glibc}), libstdc++6, libgcc-s1, passwd`,
      // The desktop package, which also runs a household server and links /usr/bin/mytv.
      "Conflicts: mytv",
      "Section: video",
      "Priority: optional",
      "Description: MyTV household server",
      " The MyTV household server for a headless machine such as a Raspberry Pi: the",
      " web app, the app phones install, and Caddy for its HTTPS address. It runs as",
      " the mytv service, with its data in /var/lib/mytv and its settings in",
      " /etc/mytv/mytv.env.",
      "",
    ].join("\n"),
  );

  const out = path.join(outDir, `mytv-server_${pkg.version}_${debArch}.deb`);
  execFileSync("dpkg-deb", ["--root-owner-group", "--build", debRoot, out], { stdio: "inherit" });
  fs.rmSync(debRoot, { recursive: true, force: true });
  return out;
}

async function main() {
  if (process.platform !== "linux") throw new Error("Build the Linux packages on Linux.");
  const only = option("arch");
  if (only && !DEB_ARCHES[only]) throw new Error(`No package for ${only}; use x64 or arm64.`);

  if (!process.argv.includes("--skip-build")) {
    run("npm", ["run", "build"]);
    run("npm", ["run", "build:server"]);
  }
  const hint = "Build it, or run without --skip-build.";
  requireFile(path.join(repoRoot, "dist", "index.html"), hint);
  requireFile(path.join(repoRoot, "dist", NOTICES_FILE), hint);
  requireFile(path.join(repoRoot, "dist-server", "server.js"), hint);
  requireFile(path.join(repoRoot, "dist-server", NOTICES_FILE), hint);
  requireFile(
    path.join(FLUTTER_WEB_DIR, "index.html"),
    "Run `npm run build:flutter-web`, or unpack a release's mytv-flutter-web tarball into clients/flutter/build.",
  );

  for (const arch of only ? [only] : Object.keys(DEB_ARCHES)) await packArch(arch);
}

async function packArch(arch) {
  const nodeDir = await fetchNode(arch);
  const caddyDir = await fetchCaddy("linux", arch);

  const outDir = path.join(repoRoot, "release");
  const name = `mytv-server-${pkg.version}-linux-${arch}`;
  const stageDir = path.join(outDir, name);
  fs.rmSync(stageDir, { recursive: true, force: true });
  fs.mkdirSync(stageDir, { recursive: true });

  fs.mkdirSync(path.join(stageDir, "bin"));
  fs.copyFileSync(
    path.join(repoRoot, "scripts", "server-package", "mytv"),
    path.join(stageDir, "bin", "mytv"),
  );
  fs.chmodSync(path.join(stageDir, "bin", "mytv"), 0o755);
  fs.mkdirSync(path.join(stageDir, "node", "bin"), { recursive: true });
  fs.copyFileSync(path.join(nodeDir, "node"), path.join(stageDir, "node", "bin", "node"));
  fs.chmodSync(path.join(stageDir, "node", "bin", "node"), 0o755);
  fs.cpSync(caddyDir, path.join(stageDir, "caddy"), { recursive: true });

  fs.cpSync(path.join(repoRoot, "dist-server"), stageDir, {
    recursive: true,
    filter: (source) => path.basename(source) !== NOTICES_FILE,
  });
  fs.cpSync(path.join(repoRoot, "dist"), path.join(stageDir, "dist"), {
    recursive: true,
    filter: (source) => path.basename(source) !== NOTICES_FILE,
  });
  // `npm run pack:flutter-web` leaves a README.txt about unpacking its tarball, and MyTV's
  // LICENSE, which this package carries at its top.
  fs.cpSync(FLUTTER_WEB_DIR, path.join(stageDir, "flutter-web"), {
    recursive: true,
    filter: (source) =>
      ![path.join(FLUTTER_WEB_DIR, "README.txt"), path.join(FLUTTER_WEB_DIR, "LICENSE")].includes(
        source,
      ),
  });
  copyNodeModules(stageDir, arch);

  fs.copyFileSync(path.join(repoRoot, "LICENSE"), path.join(stageDir, "LICENSE"));
  fs.copyFileSync(path.join(repoRoot, ".env.example"), path.join(stageDir, ".env.example"));
  writeNotices(stageDir, nodeDir);
  const glibc = requiredGlibc([
    path.join(stageDir, "node", "bin", "node"),
    path.join(stageDir, "node_modules", "better-sqlite3", "prebuilds", `linux-${arch}.node`),
  ]);
  fs.writeFileSync(path.join(stageDir, "README.txt"), readme(arch, glibc));

  const tarball = path.join(outDir, `${name}.tar.gz`);
  execFileSync("tar", [
    "-czf",
    tarball,
    "--owner=0",
    "--group=0",
    "--numeric-owner",
    "-C",
    outDir,
    name,
  ]);
  const deb = buildDeb(stageDir, outDir, arch, glibc);
  fs.rmSync(stageDir, { recursive: true, force: true });
  console.log(`Built ${path.relative(repoRoot, tarball)} and ${path.relative(repoRoot, deb)}`);
}

main().catch((err) => {
  console.error(`❌ ${err.message}`);
  process.exit(1);
});
