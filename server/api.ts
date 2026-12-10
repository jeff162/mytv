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
import { refuseOtherServer } from "./instance";
import { refuseOtherProtocol } from "./protocol";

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
import accountSettingsRoutes from "./routes/accountSettings";
import syncRoutes from "./routes/sync";

export function buildApi(): express.Router {
  const api = apiRouter();
  api.use(express.json({ limit: "50mb" }));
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
  api.use(accountSettingsRoutes);
  api.use(syncRoutes);
  return api;
}
