/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// `npm run pack:flutter-web`: builds the Flutter web build and packs it as
// `release/mytv-flutter-web-<version>.tar.gz`, the tarball a household server unpacks (a Raspberry Pi
// cannot build Flutter). The release workflow runs this too, so a local tarball and a released one
// are made the same way.
//
// `--skip-build` packs the build already in clients/flutter/build/web instead of building again.
//
// The tarball holds a `web` folder, so unpacking it in clients/flutter/build puts it where the server
// looks. MyTV's LICENSE and a README.txt go inside it; the build carries the other software's
// licenses in assets/NOTICES.

import { spawnSync } from "node:child_process";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const repoRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const buildParent = path.join(repoRoot, "clients", "flutter", "build");
const webDir = path.join(buildParent, "web");
const { version } = JSON.parse(fs.readFileSync(path.join(repoRoot, "package.json"), "utf8"));
const out = path.join(repoRoot, "release", `mytv-flutter-web-${version}.tar.gz`);

function run(command, args, options = {}) {
  // npm is a .cmd on Windows, which spawn only finds through the shell.
  const result = spawnSync(command, args, {
    cwd: repoRoot,
    stdio: "inherit",
    shell: process.platform === "win32",
    ...options,
  });
  if (result.status !== 0) {
    console.error(`${command} ${args.join(" ")} failed.`);
    process.exit(result.status ?? 1);
  }
}

if (!process.argv.includes("--skip-build")) {
  run("npm", ["run", "build:flutter-web"]);
}
if (!fs.existsSync(path.join(webDir, "index.html"))) {
  console.error(`No Flutter web build in ${webDir}. Run without --skip-build to build it.`);
  process.exit(1);
}

fs.copyFileSync(path.join(repoRoot, "LICENSE"), path.join(webDir, "LICENSE"));
fs.writeFileSync(
  path.join(webDir, "README.txt"),
  `MyTV Flutter web build ${version}

The MyTV app that phones install, served by the MyTV household server on its own port.
Unpack this archive into clients/flutter/build in the MyTV folder on the server, so that
this file ends up at clients/flutter/build/web/README.txt. To keep it elsewhere, set
MYTV_FLUTTER_WEB_DIR in the server's .env to the folder that should hold index.html and
unpack into it without the archive's top web folder:

  tar -xzf mytv-flutter-web-${version}.tar.gz -C <that folder> --strip-components=1

Then restart the server.
See the MyTV README for the HTTPS address phones install it from.

Licensed under the PolyForm Noncommercial License 1.0.0; the full text is in LICENSE.
The licenses of the other software in this build are in assets/NOTICES.
`,
);

fs.mkdirSync(path.dirname(out), { recursive: true });
// tar ships with Linux, macOS and Windows 10 and later. Relative paths, because Windows tar reads
// "C:" in an archive path as a remote host.
run(
  "tar",
  ["-czf", path.relative(repoRoot, out), "-C", path.relative(repoRoot, buildParent), "web"],
  {
    shell: false,
  },
);
console.log(`Packed ${path.relative(repoRoot, out)}`);
