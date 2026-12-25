/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// The server itself, loaded by server.ts only once this process owns the
// installation (shared/instanceLock.ts): opening the database, announcing on
// mDNS and taking the ports all happen here, after that. See server.ts for
// the system model.

import express from "express";
import fs from "fs";
import path from "path";

import { DATA_DIR, PIDFILE_PATH, writePidfile } from "./db"; // schema bootstrap + migrations
import { startCacheSweeps } from "./imageCache";
import { startMdnsAdvertising } from "./mdns";
import { startFlutterWebServer } from "./flutterWeb";
import { startBundledCaddy } from "./bundledCaddy";
import { watchCaddyRoot } from "./caddyRootChange";
import { DEFAULT_PORT } from "./caddy";
import { describeServerBuild } from "./buildInfo";
import { buildApi } from "./api";
import { startReleaseChecks } from "./releaseCheck";
import { allowedHostNames, refuseOtherHost } from "./hostCheck";
import { repairDuplicates } from "./services/duplicateRepair";
import { isTravelMode } from "../shared/travelMode";

startCacheSweeps();

const repaired = repairDuplicates();
if (repaired.sources + repaired.shows + repaired.recommendations > 0) {
  console.log(
    `[DB] Combined duplicates: ${repaired.sources} source(s), ${repaired.shows} show(s) and ` +
      `${repaired.recommendations} recommendation(s) removed.`,
  );
}

// Served as /sw.js (see where it is served for why).
const SELF_REMOVING_SERVICE_WORKER = `
self.addEventListener("install", () => self.skipWaiting());
self.addEventListener("activate", (event) => {
  event.waitUntil(
    (async () => {
      for (const name of await caches.keys()) await caches.delete(name);
      await self.registration.unregister();
      const windows = await self.clients.matchAll({ type: "window" });
      for (const client of windows) client.navigate(client.url);
    })(),
  );
});
`;

async function startServer() {
  console.log(`🚀 ${await describeServerBuild()}`);
  const app = express();
  const PORT = Number(process.env.PORT) || DEFAULT_PORT;

  // The Firebase-authenticated mode was removed. Refuse to start rather than
  // ignore the old setting: an operator who set it believes each user's data
  // is protected, and the server would silently serve every account to anyone
  // on the network.
  if (process.env.AUTHORIZATION_REQUIRED === "true") {
    throw new Error(
      "AUTHORIZATION_REQUIRED=true is no longer supported: the Firebase-authenticated " +
        "mode was removed. MyTV now runs only as a server with no login. " +
        "Remove AUTHORIZATION_REQUIRED from your environment to start.",
    );
  }
  // The device join password was removed for the same reason: an
  // operator who set it believes new devices are kept out.
  if (process.env.MYTV_DEVICE_JOIN_PASSWORD?.trim()) {
    throw new Error(
      "MYTV_DEVICE_JOIN_PASSWORD is no longer supported: any device on the household " +
        "network can join, as it can already use the web app. " +
        "Remove MYTV_DEVICE_JOIN_PASSWORD from your environment to start.",
    );
  }

  // Before anything else is served, the API and the web app's files alike.
  // Shared with the Flutter web build's port (server/flutterWeb.ts) so both
  // addresses answer the same API to the same names.
  const hostCheck = refuseOtherHost(allowedHostNames());
  app.use(hostCheck);
  const api = buildApi();
  app.use(api);

  // The web app has no service worker, so it behaves the same over HTTP and HTTPS (src/main.tsx).
  // Builds before 2026-12-07 installed one, which answers every page load from its saved bundle, so
  // neither a new build nor dev changes would show. The browser checks /sw.js for an update on each
  // load, and would otherwise get the app page, so the old worker could never be replaced. Answer
  // with a worker that deletes its caches, removes itself and reloads the pages it was serving.
  app.get("/sw.js", (_req, res) => {
    res
      .type("application/javascript")
      .set("Cache-Control", "no-store")
      .send(SELF_REMOVING_SERVICE_WORKER);
  });

  // Vite/Static Setup
  const rootPath = process.env.APP_ROOT_PATH || process.cwd();
  const isPackagedElectron = process.env.MYTV_ELECTRON_RUNTIME === "packaged";
  const hasViteConfig = fs.existsSync(path.resolve(rootPath, "vite.config.ts"));
  const shouldUseDevServer =
    process.env.NODE_ENV !== "production" && !isPackagedElectron && hasViteConfig;

  if (shouldUseDevServer) {
    // Keep the Vite dependency dev-only even though the server bundle is shared
    // between local development and the packaged Electron runtime.
    const loadVite = new Function("m", "return import(m)");
    const vite = await loadVite("vite");

    const viteServer = await vite.createServer({
      root: rootPath,
      // The host check above has already run, and Vite's own list
      // (vite.config.ts) would refuse names it answers, such as the
      // machine's name and ALLOWED_HOSTS, so dev would answer fewer names
      // than a release.
      server: { middlewareMode: true, allowedHosts: true },
      appType: "spa",
      configFile: path.resolve(rootPath, "vite.config.ts"),
    });
    app.use(viteServer.middlewares);
  } else {
    const distPath = path.join(rootPath, "dist");
    if (!fs.existsSync(path.join(distPath, "index.html"))) {
      throw new Error(`Production assets not found in ${distPath}`);
    }
    app.use(express.static(distPath));
    // By name with `root`, as in server/routes/imageProxy.ts, so an install under a hidden folder
    // (~/.local/...) is not refused.
    app.get("/{*path}", (req, res) => res.sendFile("index.html", { root: distPath }));
  }

  const travelMode = isTravelMode();
  const server = app.listen(PORT, travelMode ? "127.0.0.1" : "0.0.0.0", (err?: Error) => {
    // Express 5 calls this when the listen fails too, with the error, which
    // the "error" handler below reports. Everything here waits for the port:
    // a second start by mistake would otherwise overwrite the running
    // server's pidfile and stop its Caddy, which shares the data folder and
    // so looks like one left over from a crash (server/bundledCaddy.ts).
    if (err) return;
    writePidfile();
    console.log(`🚀 Server running on http://localhost:${PORT} (pidfile: ${PIDFILE_PATH})`);
    // Announced only once it answers, so a server that cannot take its port
    // never tells the network it is there.
    if (travelMode) {
      console.log(
        "🧳 Travel mode: MyTV answers only on this computer, and is not announced or served over HTTPS.",
      );
    } else {
      startMdnsAdvertising(PORT);
    }
    startFlutterWebServer(hostCheck, api, rootPath);
    if (!travelMode) void startBundledCaddy(DATA_DIR);
    watchCaddyRoot();
    startReleaseChecks();
  });

  server.on("error", (err: NodeJS.ErrnoException) => {
    if (err.code === "EADDRINUSE") {
      console.error(
        // Another MyTV would have been stopped by its lock (server.ts).
        `❌ Port ${PORT} is already in use by another program. Set PORT to a free one.`,
      );
    } else {
      console.error("❌ Server listen failed:", err);
    }
    process.exit(1);
  });
}

startServer().catch((err) => {
  console.error("Failed to start server:", err);
  process.exit(1);
});
