/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Which MyTV this server is: for the first line of its log, so a log sent with a problem says what was
// running, and for looking for a newer release (docs/architecture.md → "Build-time constants").
//
// - A built server (the packages' `npm run build:server`, the desktop app's main process) has the
//   version, stamp and repository put in by its Vite config, as the web app's bundle does.
// - A checkout run through tsx has no such step, so it reads them when it starts: package.json's
//   version and homepage, and the stamp from git (scripts/build-stamp.js), which is the commit the
//   server was started on, as `npm run dev` shows in the web app's About. The script is imported
//   only then, so a built server neither carries it nor runs its module body.

import fs from "fs";
import path from "path";

export interface ReleaseInfo {
  version: string;
  build: string;
  repoUrl: string;
}

async function fromCheckout(): Promise<ReleaseInfo> {
  let version = "";
  let repoUrl = "";
  try {
    const pkg = JSON.parse(
      fs.readFileSync(path.join(import.meta.dirname, "..", "package.json"), "utf8"),
    ) as { version?: unknown; homepage?: unknown };
    if (typeof pkg.version === "string") version = pkg.version;
    if (typeof pkg.homepage === "string") repoUrl = pkg.homepage;
  } catch {
    // What cannot be read is left out rather than stopping the server.
  }
  const { describeBuild } = await import("../scripts/build-stamp.js");
  return { version, build: describeBuild(), repoUrl };
}

let release: Promise<ReleaseInfo> | undefined;

/** Worked out once, since a checkout reads git for it. */
export function describeRelease(): Promise<ReleaseInfo> {
  release ??=
    typeof __APP_VERSION__ === "string"
      ? Promise.resolve({
          version: __APP_VERSION__,
          build: __APP_BUILD__,
          repoUrl: __APP_REPO_URL__,
        })
      : fromCheckout();
  return release;
}

/** "MyTV 0.6.0, build v0.6.0-14-ga1b2c3d", leaving out whatever is not known. */
export async function describeServerBuild(): Promise<string> {
  const { version, build } = await describeRelease();
  return ["MyTV" + (version ? ` ${version}` : ""), build && `build ${build}`]
    .filter(Boolean)
    .join(", ");
}
