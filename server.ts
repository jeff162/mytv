/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */
// --- Core System Model ---
// One household server: a local SQLite database (`mytv.db`) holding every
// profile under the single `local` account. There is no login; clients pick
// a profile and send its id in the `x-profile-id` header (see
// `server/auth.ts`). The trust boundary is the household network.
//
// The server also announces itself on the local network using mDNS (e.g.,
// `mytv.local`) so that users can reach the UI from TVs or phones without
// knowing the specific IP address.
//
// This file is the wiring layer only — module-level setup
// (database, image cache, AI client) happens at import time in
// `server/db.ts`, `server/imageCache.ts`, `server/ai.ts`. Per-route
// logic lives under `server/routes/` (one Express.Router per
// resource) with shared business logic in `server/services/`.

// These two first, in this order: `.env` is loaded before any module reads
// a setting, and a print-and-exit option runs before anything opens the
// database.
import "./server/loadEnv";
import "./server/commandLine";

import express from "express";
import fs from "fs";
import path from "path";

import { DATA_DIR, PIDFILE_PATH, writePidfile } from "./server/db"; // schema bootstrap + migrations
import { CACHE_DIR, runCacheSweep } from "./server/imageCache";
import { startMdnsAdvertising } from "./server/mdns";
import { startFlutterWebServer } from "./server/flutterWeb";
import { startBundledCaddy } from "./server/bundledCaddy";
import { DEFAULT_PORT } from "./server/caddy";
import { refuseOtherServer } from "./server/instance";

import configRoutes from "./server/routes/config";
import profilesRoutes from "./server/routes/profiles";
import sourcesRoutes from "./server/routes/sources";
import showsRoutes from "./server/routes/shows";
import recommendationsRoutes from "./server/routes/recommendations";
import contactsRoutes from "./server/routes/contacts";
import recommendersRoutes from "./server/routes/recommenders";
import shareRoutes from "./server/routes/share";
import searchRoutes from "./server/routes/search";
import tmdbRoutes from "./server/routes/tmdb";
import imageProxyRoutes from "./server/routes/imageProxy";
import dataIORoutes from "./server/routes/dataIO";
import accountSettingsRoutes from "./server/routes/accountSettings";
import syncRoutes from "./server/routes/sync";

// Run the orphaned-image sweep a few seconds after startup so the
// migrations and any first-request work have a chance to settle.
setTimeout(runCacheSweep, 5000);

// Served as /sw.js in dev (see where it is served for why).
const DEV_SERVICE_WORKER = `
self.addEventListener("install", () => self.skipWaiting());
self.addEventListener("activate", (event) => {
  event.waitUntil(
    (async () => {
      await self.registration.unregister();
      const windows = await self.clients.matchAll({ type: "window" });
      for (const client of windows) client.navigate(client.url);
    })(),
  );
});
`;

async function startServer() {
  console.log("🚀 startServer() called");
  const app = express();
  const PORT = Number(process.env.PORT) || DEFAULT_PORT;

  // The Firebase-authenticated mode was removed (docs/decisions.md,
  // ADR-013). Refuse to start rather than ignore the old setting: an
  // operator who set it believes each user's data is protected, and the
  // server would silently serve every account to anyone on the network.
  if (process.env.AUTHORIZATION_REQUIRED === "true") {
    throw new Error(
      "AUTHORIZATION_REQUIRED=true is no longer supported: the Firebase-authenticated " +
        "mode was removed. MyTV now runs only as a household server with no login. " +
        "Remove AUTHORIZATION_REQUIRED from your environment to start.",
    );
  }
  // The device join password was removed (ADR-011) for the same reason: an
  // operator who set it believes new devices are kept out.
  if (process.env.MYTV_DEVICE_JOIN_PASSWORD?.trim()) {
    throw new Error(
      "MYTV_DEVICE_JOIN_PASSWORD is no longer supported: any device on the household " +
        "network can join, as it can already use the web app. " +
        "Remove MYTV_DEVICE_JOIN_PASSWORD from your environment to start.",
    );
  }

  startMdnsAdvertising(PORT);

  // Everything but the web app's own files, shared with the Flutter web
  // build's port (server/flutterWeb.ts) so both addresses answer the same API.
  const api = express.Router();
  api.use(express.json({ limit: "50mb" }));
  // Express 5 leaves req.body undefined when a request has no JSON body,
  // where Express 4 gave {}. Route handlers destructure req.body directly,
  // so without this default a bodiless request crashes the handler (500)
  // instead of reaching its validation (400).
  api.use((req, _res, next) => {
    req.body ??= {};
    next();
  });
  api.use(refuseOtherServer);
  api.use("/cache", express.static(CACHE_DIR));

  // Order matters for the auth middleware: routes that don't
  // require an authenticated profile are mounted first so the
  // express trie matches them before the protected resources.
  api.use(imageProxyRoutes);
  api.use(configRoutes);
  api.use(profilesRoutes);
  api.use(sourcesRoutes);
  api.use(showsRoutes);
  api.use(recommendationsRoutes);
  api.use(contactsRoutes);
  api.use(recommendersRoutes);
  api.use(shareRoutes);
  api.use(searchRoutes);
  api.use(tmdbRoutes);
  api.use(dataIORoutes);
  api.use(accountSettingsRoutes);
  api.use(syncRoutes);
  app.use(api);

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
      server: { middlewareMode: true },
      appType: "spa",
      configFile: path.resolve(rootPath, "vite.config.ts"),
    });
    // A service worker left by a production build served on this address
    // (src/sw.ts) answers every page load from its saved bundle, so dev
    // changes never show. The browser checks /sw.js for an update on each
    // load, and Vite would answer with the app page, so the old worker could
    // never be replaced. Answer with a worker that removes itself and reloads
    // the pages it was serving.
    app.get("/sw.js", (_req, res) => {
      res.type("application/javascript").set("Cache-Control", "no-store").send(DEV_SERVICE_WORKER);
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

  const server = app.listen(PORT, "0.0.0.0", () => {
    // Write the pidfile only after the port bind succeeds — a
    // second instance racing to start will fail with EADDRINUSE
    // before getting here, so the first writer wins and we can't
    // clobber a healthy peer's pidfile.
    writePidfile();
    console.log(`🚀 Server running on http://localhost:${PORT} (pidfile: ${PIDFILE_PATH})`);
    startFlutterWebServer(api, rootPath);
    void startBundledCaddy(DATA_DIR);
  });

  server.on("error", (err: NodeJS.ErrnoException) => {
    if (err.code === "EADDRINUSE") {
      console.error(
        `❌ Port ${PORT} is already in use. Is another MyTV server running? (see ${PIDFILE_PATH})`,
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
