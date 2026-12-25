/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Serves the Flutter web build, the installed client on phones,
// on a second port beside the React app.
//
// - Its own port, because its service worker controls every page of its
//   address, which would include the React app's on a shared one. Both apps
//   also need the address's root for their start page and manifest.
// - The same API on that port, because the build uses the page's own address
//   as its server and the server sends no cross-origin headers.
// - Bound to localhost only. A phone that opened it over plain HTTP would
//   install an app that cannot open offline, as a separate install with its
//   own database. Caddy on the same machine gives phones the HTTPS address;
//   a browser on this machine can open it directly, and since localhost
//   counts as secure, the service worker runs there too.
// - Every file is served `no-cache`: the browser checks with the server
//   before reusing a file, so a new build is picked up on the next load.
//   Without it Safari guesses freshness from the file's age and can keep an
//   old `main.dart.js` for hours, and the build's service worker fetches
//   through that same cache.
// - The same host check as the main port (server/hostCheck.ts), since it
//   answers the same API.

import express from "express";
import fs from "fs";
import path from "path";

// The household port layout: 3000 is the web app over HTTP (PORT), and
// Caddy gives this build HTTPS on 3001 (server/caddy.ts). This plain-HTTP
// port, which only Caddy connects to, is 3003 rather than 3002 so that
// Caddyfiles written for the earlier layout, which forward to 3003, still
// work.
export const DEFAULT_FLUTTER_WEB_PORT = 3003;

// Where the build is: MYTV_FLUTTER_WEB_DIR when set (a server that unpacked
// the release tarball somewhere else), the packaged Electron app's resources,
// or a local `npm run build:flutter-web`. Null when there is no build there.
export function findFlutterWebDir(rootPath: string): string | null {
  const configured = process.env.MYTV_FLUTTER_WEB_DIR?.trim();
  let dir: string;
  if (configured) {
    dir = path.resolve(configured);
  } else if (process.env.MYTV_ELECTRON_RUNTIME === "packaged" && process.resourcesPath) {
    dir = path.join(process.resourcesPath, "flutter-web");
  } else {
    dir = path.join(rootPath, "clients", "flutter", "build", "web");
  }
  return fs.existsSync(path.join(dir, "index.html")) ? dir : null;
}

// What to do when there is no build. With MYTV_FLUTTER_WEB_DIR set, the
// default folder is never read, so the advice names the configured folder.
// The release tarball holds a top-level `web/` folder, so a plain extract
// into that folder lands one level too deep; that case gets the exact fix.
export function missingFlutterWebBuildMessage(): string {
  const configured = process.env.MYTV_FLUTTER_WEB_DIR?.trim();
  if (!configured) {
    return "📱 No Flutter web build found, so the phone app is not served. Build it with `npm run build:flutter-web`, or on a machine that cannot build Flutter, unpack a tarball made elsewhere with `npm run pack:flutter-web` into clients/flutter/build (see docs/DEVELOPMENT.md).";
  }
  const dir = path.resolve(configured);
  if (fs.existsSync(path.join(dir, "web", "index.html"))) {
    return `📱 The Flutter web build is in ${path.join(dir, "web")}, one folder below MYTV_FLUTTER_WEB_DIR (${dir}), so the phone app is not served. Unpack the tarball with \`tar -xzf <tarball> -C ${dir} --strip-components=1\`, or point MYTV_FLUTTER_WEB_DIR at the web folder.`;
  }
  return `📱 No Flutter web build in MYTV_FLUTTER_WEB_DIR (${dir}), so the phone app is not served. Unpack a tarball made with \`npm run pack:flutter-web\` there with \`tar -xzf <tarball> -C ${dir} --strip-components=1\` (see docs/DEVELOPMENT.md).`;
}

// Which build is in `dir`, from the build.json `npm run build:flutter-web` writes beside it
// (scripts/flutter-stamped.js): its stamp and its id, the time it was built. Null for a build made
// another way, which has no id, and installed apps are then never offered it as an update.
export function describeFlutterWebBuild(dir: string): string | null {
  let info: { id?: unknown; build?: unknown } | null = null;
  try {
    info = JSON.parse(fs.readFileSync(path.join(dir, "build.json"), "utf8"));
  } catch {
    return null;
  }
  if (typeof info?.id !== "string" || !info.id) return null;
  const build = typeof info.build === "string" && info.build ? info.build : "unstamped";
  return `${build} (built ${info.id})`;
}

export function createFlutterWebApp(
  hostCheck: express.RequestHandler,
  api: express.Router,
  dir: string,
): express.Express {
  const app = express();
  app.use(hostCheck);
  app.use(api);
  app.use(
    express.static(dir, {
      setHeaders: (res) => res.setHeader("Cache-Control", "no-cache"),
    }),
  );
  return app;
}

// A failure here leaves the main server running: the React app and the
// native clients do not need this port.
export function startFlutterWebServer(
  hostCheck: express.RequestHandler,
  api: express.Router,
  rootPath: string,
) {
  const dir = findFlutterWebDir(rootPath);
  if (!dir) {
    console.log(missingFlutterWebBuildMessage());
    return;
  }
  const port = Number(process.env.FLUTTER_WEB_PORT) || DEFAULT_FLUTTER_WEB_PORT;
  // Express 5 calls this on a failed listen too, which the handler below
  // reports (see server.ts).
  const server = createFlutterWebApp(hostCheck, api, dir).listen(
    port,
    "127.0.0.1",
    (err?: Error) => {
      if (err) return;
      const build = describeFlutterWebBuild(dir);
      console.log(
        build
          ? `📱 Flutter web build ${build} on http://localhost:${port} (from ${dir})`
          : `📱 Flutter web build on http://localhost:${port} (from ${dir}). It has no build id (build.json from \`npm run build:flutter-web\`), so installed apps are not offered it as an update.`,
      );
    },
  );
  server.on("error", (err: NodeJS.ErrnoException) => {
    if (err.code === "EADDRINUSE") {
      console.error(
        `❌ Port ${port} is already in use, so the Flutter web build is not served. Set FLUTTER_WEB_PORT to a free port.`,
      );
    } else {
      console.error("❌ Flutter web build listen failed:", err);
    }
  });
}
