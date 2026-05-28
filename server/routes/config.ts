/*
 * SPDX-License-Identifier: MIT
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import { Router } from "express";
import { getInstanceId } from "../instance";
import httpsManager from "../httpsManager";

const router = Router();

router.get("/api/config", (_req, res) => {
  const authorizationRequired = process.env.AUTHORIZATION_REQUIRED === 'true';
  // mDNS only runs in no-auth deployments (see server/mdns.ts), so
  // we only surface the configured name there. Defaults to 'mytv'
  // for parity with the mDNS module — that's the same default users
  // see at `mytv.local`.
  const mdnsName = authorizationRequired ? null : (process.env.MDNS_NAME || 'mytv');
  const httpsConfigured = Boolean(process.env.HTTPS_CERT_PATH || process.env.HTTPS_KEY_PATH || process.env.HTTPS_PORT);
  const httpsAvailable = !!httpsManager.getHttpsServer();
  const httpsPort = Number(process.env.HTTPS_PORT) || 3443;

  res.json({
    authorizationRequired,
    hasTmdb: !!process.env.TMDB_API_KEY,
    instanceId: getInstanceId(),
    mdnsName,
    httpsConfigured,
    httpsAvailable,
    httpsPort,
  });
});

export default router;
