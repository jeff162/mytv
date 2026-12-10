/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import type { NextFunction, Request, Response } from "express";
import { API_PROTOCOL_HEADER, API_PROTOCOL_VERSION } from "../src/lib/protocol";
import { SHARED_MESSAGES } from "../src/lib/sharedMessages";

// API requests a browser makes without the app's code, so without the
// header: posters in <img> tags, and the certificate a device downloads to
// trust before it has MyTV. /api/config is how a client learns the server's
// protocol before it sends anything else.
const UNVERSIONED_PATHS = new Set([
  "/api/config",
  "/api/image-proxy",
  "/api/https/caddy-root-certificate",
]);

// Refuses an API request that does not name this server's protocol
// (src/lib/protocol.ts), before any route runs. Only an exact match is
// served, so neither side ever reads a shape it doesn't know. A request
// without the header counts as older. The refusal says which side needs
// updating, and the clients keep their queued changes until it is.
export function refuseOtherProtocol(req: Request, res: Response, next: NextFunction) {
  if (!req.path.startsWith("/api/") || UNVERSIONED_PATHS.has(req.path)) return next();
  res.setHeader(API_PROTOCOL_HEADER, String(API_PROTOCOL_VERSION));
  const sent = Number(req.get(API_PROTOCOL_HEADER));
  if (sent === API_PROTOCOL_VERSION) return next();
  const serverOlder = Number.isInteger(sent) && sent > API_PROTOCOL_VERSION;
  return res.status(409).json({
    error: serverOlder ? SHARED_MESSAGES.protocolServerOlder : SHARED_MESSAGES.protocolClientOlder,
    protocolMismatch: true,
    update: serverOlder ? "server" : "client",
    protocol: API_PROTOCOL_VERSION,
  });
}
