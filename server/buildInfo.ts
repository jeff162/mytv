/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Which MyTV this server is, for the first line of its log, so a log sent with a problem says what
// was running (docs/architecture.md → "Build-time constants").
//
// - A built server (the packages' `npm run build:server`, the desktop app's main process) has the
//   version and stamp put in by its Vite config, as the web app's bundle does.
// - A checkout run through tsx has no such step, so it reads them when it starts: package.json's
//   version, and the stamp from git (scripts/build-stamp.js), which is the commit the server was
//   started on, as `npm run dev` shows in the web app's About. The script is imported only then,
//   so a built server neither carries it nor runs its module body.

import fs from "fs";
import path from "path";

async function fromCheckout(): Promise<{ version: string; build: string }> {
  let version = "";
  try {
    const pkg = JSON.parse(
      fs.readFileSync(path.join(import.meta.dirname, "..", "package.json"), "utf8"),
    ) as { version?: unknown };
    if (typeof pkg.version === "string") version = pkg.version;
  } catch {
    // A version that cannot be read is left out of the line rather than stopping the server.
  }
  const { describeBuild } = await import("../scripts/build-stamp.js");
  return { version, build: describeBuild() };
}

let described: Promise<string> | undefined;

/**
 * "MyTV 0.6.0, build v0.6.0-14-ga1b2c3d", leaving out whatever is not known. Worked out once, since
 * a checkout reads git for it, and the server's log and `GET /api/https` both ask.
 */
export function describeServerBuild(): Promise<string> {
  described ??= (async () => {
    const { version, build } =
      typeof __APP_VERSION__ === "string"
        ? { version: __APP_VERSION__, build: __APP_BUILD__ }
        : await fromCheckout();
    return ["MyTV" + (version ? ` ${version}` : ""), build && `build ${build}`]
      .filter(Boolean)
      .join(", ");
  })();
  return described;
}
