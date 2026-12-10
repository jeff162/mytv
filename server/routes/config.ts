/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import { apiRouter } from "../apiRouter";
import { BACKUP_FORMAT_VERSION } from "../backupFormat";
import { getInstanceId, getMdnsName, getServerName } from "../instance";
import { API_PROTOCOL_HEADER, API_PROTOCOL_VERSION } from "../../src/lib/protocol";

const router = apiRouter();

router.get("/api/config", (_req, res) => {
  const mdnsName = getMdnsName();
  const serverName = getServerName();
  const canProvideTmdbKey =
    process.env.PROVIDE_TMDB_KEY_TO_CLIENTS === "true" && !!process.env.TMDB_API_KEY;

  // In a header too, which the web app's HEAD check reads.
  res.setHeader(API_PROTOCOL_HEADER, String(API_PROTOCOL_VERSION));
  res.json({
    hasTmdb: !!process.env.TMDB_API_KEY,
    canProvideTmdbKey,
    instanceId: getInstanceId(),
    mdnsName,
    serverName,
    backupFormat: BACKUP_FORMAT_VERSION,
    protocol: API_PROTOCOL_VERSION,
  });
});

export default router;
