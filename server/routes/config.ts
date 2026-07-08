/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import { Router } from "express";
import { getInstanceId } from "../instance";

const router = Router();

router.get("/api/config", (_req, res) => {
  const authorizationRequired = process.env.AUTHORIZATION_REQUIRED === 'true';
  // mDNS only runs in no-auth deployments (see server/mdns.ts), so
  // we only surface the configured name there. Defaults to 'mytv'
  // for parity with the mDNS module — that's the same default users
  // see at `mytv.local`.
  const mdnsName = authorizationRequired ? null : (process.env.MDNS_NAME || 'mytv');
  const serverName = (process.env.MYTV_SERVER_NAME || 'MyTV').trim() || 'MyTV';
  const canProvideTmdbKey =
    process.env.PROVIDE_TMDB_KEY_TO_CLIENTS === 'true' &&
    !!process.env.TMDB_API_KEY;

  res.json({
    authorizationRequired,
    hasTmdb: !!process.env.TMDB_API_KEY,
    canProvideTmdbKey,
    instanceId: getInstanceId(),
    mdnsName,
    serverName,
  });
});

export default router;
