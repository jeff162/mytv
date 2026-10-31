/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import { Router } from "express";
import { getInstanceId } from "../instance";

const router = Router();

router.get("/api/config", (_req, res) => {
  // Defaults to 'mytv' for parity with the mDNS module (server/mdns.ts)
  // — that's the same default users see at `mytv.local`.
  const mdnsName = process.env.MDNS_NAME || 'mytv';
  const serverName = (process.env.MYTV_SERVER_NAME || 'MyTV').trim() || 'MyTV';
  const canProvideTmdbKey =
    process.env.PROVIDE_TMDB_KEY_TO_CLIENTS === 'true' &&
    !!process.env.TMDB_API_KEY;

  res.json({
    hasTmdb: !!process.env.TMDB_API_KEY,
    canProvideTmdbKey,
    instanceId: getInstanceId(),
    mdnsName,
    serverName,
  });
});

export default router;
