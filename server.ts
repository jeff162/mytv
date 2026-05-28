/*
 * SPDX-License-Identifier: MIT
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */
// --- Core System Model ---
// This Express application operates in two distinct modes:
// 1. Firebase Mode: Uses Firebase Auth (when a valid firebase config exists in the UI).
// 2. Local Mode: Uses a local SQLite database (`mytv.db`) and a custom Profile system.
//    In this mode, "authentication" is simulated by passing the active profile's UUID
//    in the `x-user-id` header for all protected API calls.
//
// When running locally, the server also attempts to announce itself on the local network
// using mDNS (e.g., `mytv.local`) so that users can reach the UI from TVs or phones
// without knowing the specific IP address.
//
// This file is the wiring layer only — module-level setup
// (database, image cache, AI client) happens at import time in
// `server/db.ts`, `server/imageCache.ts`, `server/ai.ts`. Per-route
// logic lives under `server/routes/` (one Express.Router per
// resource) with shared business logic in `server/services/`.

import express from "express";
import fs from "fs";
import https from "https";
import path from "path";
import dotenv from "dotenv";

dotenv.config();

import { PIDFILE_PATH, writePidfile } from "./server/db";  // schema bootstrap + migrations
import { CACHE_DIR, runCacheSweep } from "./server/imageCache";
import { startMdnsAdvertising } from "./server/mdns";

import configRoutes from "./server/routes/config";
import profilesRoutes from "./server/routes/profiles";
import sourcesRoutes from "./server/routes/sources";
import showsRoutes from "./server/routes/shows";
import recommendationsRoutes from "./server/routes/recommendations";
import contactsRoutes from "./server/routes/contacts";
import shareRoutes from "./server/routes/share";
import networkPreferencesRoutes from "./server/routes/networkPreferences";
import searchRoutes from "./server/routes/search";
import tmdbRoutes from "./server/routes/tmdb";
import imageProxyRoutes from "./server/routes/imageProxy";
import dataIORoutes from "./server/routes/dataIO";
import accountSettingsRoutes from "./server/routes/accountSettings";
import httpsRoutes from "./server/routes/https";

// Run the orphaned-image sweep a few seconds after startup so the
// migrations and any first-request work have a chance to settle.
setTimeout(runCacheSweep, 5000);

async function startServer() {
   console.log("🚀 startServer() called");
   const app = express();
   const PORT = Number(process.env.PORT) || 3000;
   const HTTPS_PORT = Number(process.env.HTTPS_PORT) || 3443;
   const HTTPS_CERT_PATH = process.env.HTTPS_CERT_PATH || path.resolve(process.cwd(), 'certs', 'cert.pem');
   const HTTPS_KEY_PATH = process.env.HTTPS_KEY_PATH || path.resolve(process.cwd(), 'certs', 'key.pem');

   function tryCreateHttpsServer(app: express.Express): https.Server | null {
      if (!HTTPS_CERT_PATH || !HTTPS_KEY_PATH) {
         console.log('⚠️ HTTPS disabled: set HTTPS_CERT_PATH and HTTPS_KEY_PATH to enable secure LAN access.');
         return null;
      }
      try {
         const cert = fs.readFileSync(path.resolve(HTTPS_CERT_PATH));
         const key = fs.readFileSync(path.resolve(HTTPS_KEY_PATH));
         return https.createServer({ cert, key }, app);
      } catch (err) {
         console.warn('⚠️ HTTPS certificate setup failed. Running HTTP only.');
         console.warn(err);
         return null;
      }
   }

   if (process.env.LOCAL_DB_MODE !== undefined) {
      console.warn(
         "[mytv] LOCAL_DB_MODE is deprecated. Use AUTHORIZATION_REQUIRED instead — " +
         "the boolean is inverted (LOCAL_DB_MODE=true → AUTHORIZATION_REQUIRED=false).",
      );
   }
   const authorizationRequired = process.env.AUTHORIZATION_REQUIRED === 'true';
   // Try to create HTTPS server and support hot-reload via httpsManager
   const httpsManager = await import('./server/httpsManager');
   const httpsServer = httpsManager.createHttpsServerIfAvailable(app, HTTPS_CERT_PATH, HTTPS_KEY_PATH, HTTPS_PORT as number | undefined);

   if (!authorizationRequired) {
      startMdnsAdvertising(PORT, httpsServer ? HTTPS_PORT : undefined);
   }

   app.use(express.json({ limit: '50mb' }));
   app.use('/cache', express.static(CACHE_DIR));

     // Redirect plain HTTP requests to HTTPS for LAN hosts when HTTPS is enabled.
     // Skip this redirect for localhost/127.0.0.1 and packaged Electron to avoid
     // interfering with local development and the Electron runtime.
     app.use((req, res, next) => {
        if (!httpsServer) return next();
        const host = (req.headers.host || '').split(':')[0];
        if (!host) return next();
        if (host === 'localhost' || host === '127.0.0.1' || host === '::1') return next();
        if (process.env.MYTV_ELECTRON_RUNTIME === 'packaged') return next();
        if (req.secure || req.headers['x-forwarded-proto'] === 'https') return next();
        const httpsPort = Number(process.env.HTTPS_PORT) || 3443;
        const portSuffix = httpsPort === 443 ? '' : `:${httpsPort}`;
        return res.redirect(307, `https://${host}${portSuffix}${req.originalUrl}`);
     });

   // Order matters for the auth middleware: routes that don't
   // require an authenticated profile are mounted first so the
   // express trie matches them before the protected resources.
   app.use(imageProxyRoutes);
   app.use(configRoutes);
   app.use(profilesRoutes);
   app.use(sourcesRoutes);
   app.use(showsRoutes);
   app.use(recommendationsRoutes);
   app.use(contactsRoutes);
   app.use(shareRoutes);
   app.use(networkPreferencesRoutes);
   app.use(searchRoutes);
   app.use(tmdbRoutes);
   app.use(dataIORoutes);
   app.use(accountSettingsRoutes);
   app.use(httpsRoutes);

  // Vite/Static Setup
   const rootPath = process.env.APP_ROOT_PATH || process.cwd();
   const isPackagedElectron = process.env.MYTV_ELECTRON_RUNTIME === 'packaged';
   const hasViteConfig = fs.existsSync(path.resolve(rootPath, 'vite.config.ts'));
   const shouldUseDevServer = process.env.NODE_ENV !== "production" && !isPackagedElectron && hasViteConfig;

   if (shouldUseDevServer) {
      // Keep the Vite dependency dev-only even though the server bundle is shared
      // between local development and the packaged Electron runtime.
      const loadVite = new Function('m', 'return import(m)');
      const vite = await loadVite('vite');
      
      const viteServer = await vite.createServer({
         root: rootPath,
         server: { middlewareMode: true },
         appType: "spa",
         configFile: path.resolve(rootPath, 'vite.config.ts'),
      });
      app.use(viteServer.middlewares);
   } else {
      const distPath = path.join(rootPath, 'dist');
      if (!fs.existsSync(path.join(distPath, 'index.html'))) {
         throw new Error(`Production assets not found in ${distPath}`);
      }
      app.use(express.static(distPath));
      app.get('*', (req, res) => res.sendFile(path.join(distPath, 'index.html')));
   }

   const server = app.listen(PORT, "0.0.0.0", () => {
      // Write the pidfile only after the port bind succeeds — a
      // second instance racing to start will fail with EADDRINUSE
      // before getting here, so the first writer wins and we can't
      // clobber a healthy peer's pidfile.
      writePidfile();
      console.log(`🚀 Server running on http://localhost:${PORT} (pidfile: ${PIDFILE_PATH})`);
   });

   server.on('error', (err: NodeJS.ErrnoException) => {
      if (err.code === 'EADDRINUSE') {
         console.error(`❌ Port ${PORT} is already in use. Is another MyTV server running? (see ${PIDFILE_PATH})`);
      } else {
         console.error('❌ Server listen failed:', err);
      }
      process.exit(1);
   });

   // httpsManager already listened if certs were present. If not, nothing to do.
   if (httpsServer) {
      httpsServer.on('error', (err: NodeJS.ErrnoException) => {
         if (err.code === 'EADDRINUSE') {
            console.error(`❌ HTTPS port ${HTTPS_PORT} is already in use.`);
         } else {
            console.error('❌ HTTPS server listen failed:', err);
         }
         process.exit(1);
      });
   }
}

startServer().catch((err) => {
   console.error("Failed to start server:", err);
   process.exit(1);
});
