/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// The household server's API: everything but the web app's own files. One
// builder, so every place that serves it serves the same thing: the server's
// own port, the Flutter web build's port (server/flutterWeb.ts) and the
// cross-client sync test (scripts/crossClientTest.ts), which checks the
// Flutter client against the API as it ships.

import express from "express";

import { apiRouter } from "./apiRouter";
import { isTransientDatabaseError } from "./db";
import { refuseOtherServer } from "./instance";
import { refuseOtherProtocol } from "./protocol";
import { refuseReplayAfterRestore } from "./services/syncGenerations";

import configRoutes from "./routes/config";
import httpsRoutes from "./routes/https";
import profilesRoutes from "./routes/profiles";
import sourcesRoutes from "./routes/sources";
import showsRoutes from "./routes/shows";
import recommendationsRoutes from "./routes/recommendations";
import contactsRoutes from "./routes/contacts";
import recommendersRoutes from "./routes/recommenders";
import shareRoutes from "./routes/share";
import searchRoutes from "./routes/search";
import tmdbRoutes from "./routes/tmdb";
import imageProxyRoutes from "./routes/imageProxy";
import dataIORoutes from "./routes/dataIO";
import syncRoutes from "./routes/sync";

// Most requests carry one row or a short list, and a 1 MB body leaves a
// share code room for thousands of shows. These carry many whole rows or
// titles' TMDB data (a backup, a batch of pushed changes, a profile a device
// adds with everything queued for it, titles), so they alone take the large limit,
// which keeps any other route from being made to read and parse 50 MB.
const LARGE_BODY_PATHS = new Set([
  "/api/import",
  "/api/sync/push",
  "/api/sync/profiles",
  "/api/sync/titles",
]);
const parseJson = express.json({ limit: "1mb" });
const parseLargeJson = express.json({ limit: "50mb" });

export function buildApi(): express.Router {
  const api = apiRouter();
  api.use((req, res, next) =>
    (LARGE_BODY_PATHS.has(req.path) ? parseLargeJson : parseJson)(req, res, next),
  );
  // Express 5 leaves req.body undefined when a request has no JSON body,
  // where Express 4 gave {}. Route handlers destructure req.body directly,
  // so without this default a bodiless request crashes the handler (500)
  // instead of reaching its validation (400).
  api.use((req, _res, next) => {
    req.body ??= {};
    next();
  });
  // The protocol first: a client that speaks another one may not read the
  // other refusals either.
  api.use(refuseOtherProtocol);
  api.use(refuseOtherServer);
  api.use(refuseReplayAfterRestore);

  // Order matters for the auth middleware: routes that don't
  // require an authenticated profile are mounted first so the
  // express trie matches them before the protected resources.
  api.use(imageProxyRoutes);
  api.use(configRoutes);
  api.use(httpsRoutes);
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
  api.use(syncRoutes);
  api.use(answerError);
  return api;
}

// A request that failed without a route answering it (a route threw, or its
// body could not be read) is answered in JSON, as the API's own refusals are,
// rather than with Express's HTML page. The web app's offline replay takes an
// answer that is not JSON as a proxy's, and `retry` tells it whether to keep
// the request to send again (isTransientDatabaseError).
const answerError: express.ErrorRequestHandler = (error, req, res, next) => {
  if (res.headersSent) return next(error);
  const declared = Number(error?.status ?? error?.statusCode);
  const status = Number.isInteger(declared) && declared >= 400 && declared < 600 ? declared : 500;
  if (status >= 500) console.error(`[api] ${req.method} ${req.originalUrl} failed:`, error);
  res.status(status).json({
    // Express marks the errors whose message is safe to show (`expose`).
    error:
      status < 500 && error?.expose && typeof error.message === "string"
        ? error.message
        : "The server could not complete this request.",
    retry: status >= 500 && isTransientDatabaseError(error),
  });
};
