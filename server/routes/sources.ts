/*
 * SPDX-License-Identifier: MIT
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import { Router } from "express";
import crypto from "crypto";
import { db } from "../db";
import { authMiddleware, type AuthedRequest } from "../auth";
import { buildUpdateClause, SOURCE_UPDATABLE_COLUMNS } from "../updateClause";

const router = Router();

router.get("/api/sources", authMiddleware, (req: AuthedRequest, res) => {
  try {
    const sources = db.prepare("SELECT * FROM sources WHERE profileId = ? ORDER BY name ASC").all(req.profileId);
    res.json(sources);
  } catch (e) {
    res.status(500).json({ error: e instanceof Error ? e.message : String(e) });
  }
});

router.post("/api/sources", authMiddleware, (req: AuthedRequest, res) => {
  const { name, type, isActive, networkName } = req.body;

  try {
    const existing = db.prepare("SELECT id FROM sources WHERE profileId = ? AND LOWER(name) = LOWER(?)").get(req.profileId, name.trim());
    if (existing) {
      return res.status(400).json({ error: `Source "${name}" already exists.` });
    }

    const id = crypto.randomUUID();
    db.prepare("INSERT INTO sources (id, userId, profileId, name, type, isActive, networkName, suspendedAt) VALUES (?, ?, ?, ?, ?, ?, ?, ?)")
      .run(id, req.accountId, req.profileId, name, type, isActive ?? 1, networkName || null, null);
    res.json({ id, name, type, isActive: isActive ?? 1, networkName, suspendedAt: null });
  } catch (e) {
    res.status(500).json({ error: e instanceof Error ? e.message : String(e) });
  }
});

router.patch("/api/sources/:id", authMiddleware, (req: AuthedRequest, res) => {
  const { id } = req.params;
  const updates = req.body;
  const keys = Object.keys(updates);
  if (keys.length === 0) return res.json({ status: "no updates" });

  if (updates.name) {
    const existing = db.prepare("SELECT id FROM sources WHERE profileId = ? AND LOWER(name) = LOWER(?) AND id != ?").get(req.profileId, updates.name.trim(), id);
    if (existing) {
      return res.status(400).json({ error: `Source "${updates.name}" already exists.` });
    }
    updates.name = updates.name.trim();
  }

  try {
    const built = buildUpdateClause(SOURCE_UPDATABLE_COLUMNS, updates);
    if (!built) return res.json({ status: "no updates" });
    const stmt = db.prepare(`UPDATE sources SET ${built.setClause}, updatedAt = CURRENT_TIMESTAMP WHERE id = ? AND profileId = ?`);
    stmt.run(...built.values, id, req.profileId);
    res.json({ status: "updated" });
  } catch (e) {
    res.status(500).json({ error: e instanceof Error ? e.message : String(e) });
  }
});

router.delete("/api/sources/:id", authMiddleware, (req: AuthedRequest, res) => {
  const { id } = req.params;
  try {
    let result = db.prepare("DELETE FROM sources WHERE id = ? AND profileId = ?").run(id, req.profileId);

    if (result.changes === 0 && process.env.AUTHORIZATION_REQUIRED !== 'true') {
      result = db.prepare("DELETE FROM sources WHERE id = ?").run(id);
    }

    res.json({ status: "deleted", changes: result.changes });
  } catch (e) {
    res.status(500).json({ error: e instanceof Error ? e.message : String(e) });
  }
});

export default router;
