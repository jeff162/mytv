/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// `npm run pack:flutter-web` (through scripts/pack.js, which builds or checks the build first): packs
// the Flutter web build as `release/mytv-flutter-web-<version>.tar.gz`, the tarball a household
// server unpacks (a Raspberry Pi cannot build Flutter). The release workflow runs this too, so a
// local tarball and a released one are made the same way.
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

export function packFlutterWeb() {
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
  const tarArgs = [
    "-czf",
    path.relative(repoRoot, out),
    "-C",
    path.relative(repoRoot, buildParent),
    "web",
  ];
  if (spawnSync("tar", tarArgs, { cwd: repoRoot, stdio: "inherit" }).status !== 0) {
    throw new Error(`tar ${tarArgs.join(" ")} failed.`);
  }
  console.log(`Packed ${path.relative(repoRoot, out)}`);
}
