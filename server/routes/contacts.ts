/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import { Router } from "express";
import crypto from "crypto";
import { db } from "../db";
import { authMiddleware, type AuthedRequest } from "../auth";
import type { ContactRow } from "../db/types";
import { buildUpdateClause, CONTACT_UPDATABLE_COLUMNS } from "../updateClause";
import { recordServerSyncOperation } from "../services/syncLog";
import { listContacts } from "../services/profileSnapshot";
import { editedFields, recordFieldEdits } from "../services/fieldEdits";

const router = Router();

// Suggest contact additions: the names recommenders are recorded under as
// text (no friend linked) that no friend has, ignoring case, each once.
router.get("/api/contacts/suggestions", authMiddleware, (req: AuthedRequest, res) => {
  const rows = db
    .prepare(
      `SELECT name FROM recommenders r WHERE profileId = ? AND contactId IS NULL
       AND NOT EXISTS (
         SELECT 1 FROM contacts c WHERE c.profileId = r.profileId AND LOWER(TRIM(c.name)) = LOWER(TRIM(r.name))
       )
       ORDER BY createdAt, id`,
    )
    .all(req.profileId) as Array<{ name: string }>;
  const suggestions = new Map<string, string>();
  for (const { name } of rows) {
    const key = name.trim().toLowerCase();
    if (!suggestions.has(key)) suggestions.set(key, name.trim());
  }
  res.json([...suggestions.values()].sort());
});

router.get("/api/contacts", authMiddleware, (req: AuthedRequest, res) => {
  res.json(listContacts(req.profileId));
});

router.post("/api/contacts", authMiddleware, (req: AuthedRequest, res) => {
  const accountId = req.accountId || "local";
  const activeProfileId = req.profileId || "default";
  // `friendProfileId` is the friend's profile id (the sender when a
  // share bundle arrives). Backward-compatible with offline-queued
  // requests that still use the old `profileId` field name.
  const { id: requestedId, name: rawName, friendProfileId, profileId, secret } = req.body;
  if (typeof rawName !== "string" || !rawName.trim()) {
    return res.status(400).json({ error: "Contact name is required." });
  }
  const name = rawName.trim();
  const friendId = friendProfileId ?? profileId ?? null;
  const id = typeof requestedId === "string" && requestedId ? requestedId : crypto.randomUUID();
  db.prepare(
    "INSERT INTO contacts (id, userId, profileId, name, friendProfileId, secret) VALUES (?, ?, ?, ?, ?, ?)",
  ).run(id, accountId, activeProfileId, name, friendId, secret);
  const row = selectContactForSync(id, activeProfileId);
  if (row) {
    recordServerSyncOperation({
      accountId,
      profileId: activeProfileId,
      entityType: "contact",
      entityId: id,
      action: "create",
      payload: contactSyncPayload(row),
      createdAt: row.updatedAt,
      requestMethod: req.method,
      requestUrl: req.originalUrl,
    });
  }
  res.json({ id, name, friendProfileId: friendId, secret });
});

router.patch("/api/contacts/:id", authMiddleware, (req: AuthedRequest, res) => {
  const accountId = req.accountId || "local";
  const activeProfileId = req.profileId || "default";
  const payload = req.body as Record<string, unknown>;
  if (payload.name !== undefined && (typeof payload.name !== "string" || !payload.name.trim())) {
    return res.status(400).json({ error: "name must be a non-empty string when provided" });
  }

  const updates: Record<string, unknown> = { updatedAt: Date.now() };
  if (payload.name !== undefined) {
    updates.name = typeof payload.name === "string" ? payload.name.trim() : payload.name;
  }
  if (payload.friendProfileId !== undefined) {
    updates.friendProfileId =
      typeof payload.friendProfileId === "string" && payload.friendProfileId.trim()
        ? payload.friendProfileId.trim()
        : null;
  }
  if (payload.secret !== undefined) {
    updates.secret =
      typeof payload.secret === "string" && payload.secret.trim() ? payload.secret.trim() : null;
  }

  const built = buildUpdateClause(CONTACT_UPDATABLE_COLUMNS, updates);
  if (!built) {
    return res.json({ success: true, status: "no updates" });
  }

  const editedAt = Date.now();
  const result = db
    .prepare(`UPDATE contacts SET ${built.setClause}, updatedAt = ? WHERE id = ? AND profileId = ?`)
    .run(...built.values, editedAt, req.params.id, activeProfileId);
  if (result.changes === 0) {
    return res.status(404).json({ error: "Contact not found" });
  }
  recordFieldEdits(
    activeProfileId,
    "contact",
    req.params.id,
    editedFields(updates, CONTACT_UPDATABLE_COLUMNS),
    editedAt,
  );
  const row = selectContactForSync(req.params.id, activeProfileId);
  if (row) {
    recordServerSyncOperation({
      accountId,
      profileId: activeProfileId,
      entityType: "contact",
      entityId: req.params.id,
      action: "update",
      payload: contactSyncPayload(row),
      createdAt: row.updatedAt,
      requestMethod: req.method,
      requestUrl: req.originalUrl,
    });
  }
  res.json({ success: true });
});

router.delete("/api/contacts/:id", authMiddleware, (req: AuthedRequest, res) => {
  const accountId = req.accountId || "local";
  const activeProfileId = req.profileId || "default";
  const row = selectContactForSync(req.params.id, activeProfileId);
  const result = db
    .prepare("DELETE FROM contacts WHERE id = ? AND profileId = ?")
    .run(req.params.id, activeProfileId);
  if (row && result.changes > 0) {
    recordServerSyncOperation({
      accountId,
      profileId: activeProfileId,
      entityType: "contact",
      entityId: req.params.id,
      action: "delete",
      payload: {
        id: req.params.id,
        profileId: activeProfileId,
        updatedAt: Date.now(),
      },
      requestMethod: req.method,
      requestUrl: req.originalUrl,
    });
  }
  res.json({ success: true });
});

export default router;

function selectContactForSync(id: string, profileId: string): ContactRow | null {
  return (
    (db.prepare("SELECT * FROM contacts WHERE id = ? AND profileId = ?").get(id, profileId) as
      ContactRow | undefined) ?? null
  );
}

function contactSyncPayload(row: ContactRow): Record<string, unknown> {
  return { ...row };
}
