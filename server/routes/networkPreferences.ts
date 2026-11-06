/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import { Router } from "express";
import { db } from "../db";
import { authMiddleware, type AuthedRequest } from "../auth";

const router = Router();

router.get("/api/network-preferences", authMiddleware, (req: AuthedRequest, res) => {
  try {
    const prefs = db
      .prepare("SELECT * FROM network_preferences WHERE profileId = ?")
      .all(req.profileId);
    res.json(prefs);
  } catch (e) {
    res.status(500).json({ error: e instanceof Error ? e.message : String(e) });
  }
});

router.post("/api/network-preferences", authMiddleware, (req: AuthedRequest, res) => {
  const { networkName, serviceName } = req.body;
  if (!networkName || !serviceName)
    return res.status(400).json({ error: "Network and service names required" });

  try {
    db.prepare(
      `
      INSERT INTO network_preferences (userId, profileId, networkName, serviceName, updatedAt)
      VALUES (?, ?, ?, ?, ?)
      ON CONFLICT(userId, networkName) DO UPDATE SET
        serviceName = EXCLUDED.serviceName,
        updatedAt = EXCLUDED.updatedAt
    `,
    ).run(req.accountId, req.profileId, networkName, serviceName, Date.now());
    res.json({ success: true });
  } catch (e) {
    res.status(500).json({ error: e instanceof Error ? e.message : String(e) });
  }
});

export default router;
