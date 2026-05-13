/*
 * SPDX-License-Identifier: MIT
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import { Router } from "express";
import crypto from "crypto";
import { db } from "../db";
import { authMiddleware, type AuthedRequest } from "../auth";
import { buildUpdateClause, SOURCE_UPDATABLE_COLUMNS } from "../updateClause";
import type { SourceRow } from "../db/types";
import { normalizeSourceLinks, validateSourceLinks } from "../sourceRelations";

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
  const incoming = normalizeSourceLinks(req.body ?? {});
  const { name, type, isActive, networkName, aliasForSourceId, providedBySourceId } = incoming;

  try {
    const accountId = req.accountId || 'local';
    const profileId = req.profileId || '';
    const trimmedName = String(name || '').trim();
    if (!trimmedName) return res.status(400).json({ error: "Source name is required." });

    const existing = db.prepare("SELECT id FROM sources WHERE profileId = ? AND LOWER(name) = LOWER(?)").get(profileId, trimmedName);
    if (existing) {
      return res.status(400).json({ error: `Source \"${trimmedName}\" already exists.` });
    }

    const id = crypto.randomUUID();
    const allSources = db.prepare("SELECT * FROM sources WHERE profileId = ?").all(profileId) as SourceRow[];
    const validationError = validateSourceLinks(id, [...allSources, {
      id,
      userId: accountId,
      profileId,
      name: trimmedName,
      type,
      isActive: isActive ?? 1,
      networkName: networkName || null,
      aliasForSourceId: aliasForSourceId || null,
      providedBySourceId: aliasForSourceId ? null : (providedBySourceId || null),
      suspendedAt: null,
      updatedAt: new Date().toISOString(),
    }], { aliasForSourceId, providedBySourceId });
    if (validationError) return res.status(400).json({ error: validationError });

    db.prepare("INSERT INTO sources (id, userId, profileId, name, type, isActive, networkName, aliasForSourceId, providedBySourceId, suspendedAt) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)")
      .run(id, accountId, profileId, trimmedName, type, isActive ?? 1, networkName || null, aliasForSourceId || null, aliasForSourceId ? null : (providedBySourceId || null), null);
    res.json({
      id,
      name: trimmedName,
      type,
      isActive: isActive ?? 1,
      networkName: networkName || null,
      aliasForSourceId: aliasForSourceId || null,
      providedBySourceId: aliasForSourceId ? null : (providedBySourceId || null),
      suspendedAt: null,
    });
  } catch (e) {
    res.status(500).json({ error: e instanceof Error ? e.message : String(e) });
  }
});

router.patch("/api/sources/:id", authMiddleware, (req: AuthedRequest, res) => {
  const { id } = req.params;
  const updates = normalizeSourceLinks(req.body ?? {});
  const keys = Object.keys(updates);
  if (keys.length === 0) return res.json({ status: "no updates" });

  if (updates.name) {
    const existing = db.prepare("SELECT id FROM sources WHERE profileId = ? AND LOWER(name) = LOWER(?) AND id != ?").get(req.profileId, updates.name.trim(), id);
    if (existing) {
      return res.status(400).json({ error: `Source \"${updates.name}\" already exists.` });
    }
    updates.name = updates.name.trim();
  }

  try {
    const allSources = db.prepare("SELECT * FROM sources WHERE profileId = ?").all(req.profileId) as SourceRow[];
    const validationError = validateSourceLinks(id, allSources, updates);
    if (validationError) return res.status(400).json({ error: validationError });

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
    const profileId = req.profileId;
    const result = db.transaction(() => {
      db.prepare("UPDATE sources SET aliasForSourceId = NULL, updatedAt = CURRENT_TIMESTAMP WHERE profileId = ? AND aliasForSourceId = ?").run(profileId, id);
      db.prepare("UPDATE sources SET providedBySourceId = NULL, updatedAt = CURRENT_TIMESTAMP WHERE profileId = ? AND providedBySourceId = ?").run(profileId, id);

      let deleted = db.prepare("DELETE FROM sources WHERE id = ? AND profileId = ?").run(id, profileId);
      if (deleted.changes === 0 && process.env.AUTHORIZATION_REQUIRED !== 'true') {
        db.prepare("UPDATE sources SET aliasForSourceId = NULL, updatedAt = CURRENT_TIMESTAMP WHERE aliasForSourceId = ?").run(id);
        db.prepare("UPDATE sources SET providedBySourceId = NULL, updatedAt = CURRENT_TIMESTAMP WHERE providedBySourceId = ?").run(id);
        deleted = db.prepare("DELETE FROM sources WHERE id = ?").run(id);
      }
      return deleted;
    })();

    res.json({ status: "deleted", changes: result.changes });
  } catch (e) {
    res.status(500).json({ error: e instanceof Error ? e.message : String(e) });
  }
});

export default router;
