/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import { apiRouter } from "../apiRouter";
import crypto from "crypto";
import { db } from "../db";
import { authMiddleware, type AuthedRequest } from "../auth";
import type { ContactRow } from "../db/types";
import { buildUpdateClause, CONTACT_UPDATABLE_COLUMNS } from "../updateClause";
import { recordServerSyncOperation } from "../services/syncLog";
import { listContacts } from "../services/profileSnapshot";
import { readFriendProfileId } from "../friendLink";
import { SHARED_MESSAGES } from "../../src/lib/sharedMessages";
import {
  editedFields,
  fieldEditTimes,
  newerFields,
  recordFieldEdits,
  requestEditTime,
} from "../services/fieldEdits";

const router = apiRouter();

// Suggest contact additions: the names recommenders are recorded under as
// text (no friend linked) that no friend has, ignoring case, each once.
router.get("/api/contacts/suggestions", authMiddleware, (req: AuthedRequest, res) => {
  const rows = db
    .prepare(
      `SELECT name FROM recommenders r WHERE profileId = ? AND contactId IS NULL
       AND NOT EXISTS (
         SELECT 1 FROM contacts c WHERE c.profileId = r.profileId AND match_key(c.name) = match_key(r.name)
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
  const activeProfileId = req.profileId || "default";
  // `friendProfileId` is the friend's profile id, absent for a friend
  // known only by name.
  const { id: requestedId, name: rawName, friendProfileId } = req.body;
  if (typeof rawName !== "string" || !rawName.trim()) {
    return res.status(400).json({ error: "Contact name is required." });
  }
  const name = rawName.trim();
  const friendId = readFriendProfileId(friendProfileId);
  if (friendId === activeProfileId) {
    return res.status(400).json({ error: SHARED_MESSAGES.friendSelf });
  }
  const id = typeof requestedId === "string" && requestedId ? requestedId : crypto.randomUUID();
  // The same create arriving again from an offline replay changes nothing.
  if (selectContactForSync(id, activeProfileId)) {
    return res.json({ id, name, friendProfileId: friendId });
  }
  db.transaction(() => {
    db.prepare(
      "INSERT INTO contacts (id, profileId, name, friendProfileId) VALUES (?, ?, ?, ?)",
    ).run(id, activeProfileId, name, friendId);
    const row = selectContactForSync(id, activeProfileId);
    if (row) {
      recordServerSyncOperation({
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
  })();
  res.json({ id, name, friendProfileId: friendId });
});

router.patch("/api/contacts/:id", authMiddleware, (req: AuthedRequest, res) => {
  const activeProfileId = req.profileId || "default";
  const payload = req.body as Record<string, unknown>;
  if (payload.name !== undefined && (typeof payload.name !== "string" || !payload.name.trim())) {
    return res.status(400).json({ error: "name must be a non-empty string when provided" });
  }

  const updates: Record<string, unknown> = {};
  if (payload.name !== undefined) {
    updates.name = typeof payload.name === "string" ? payload.name.trim() : payload.name;
  }
  if (payload.friendProfileId !== undefined) {
    updates.friendProfileId = readFriendProfileId(payload.friendProfileId);
    if (updates.friendProfileId === activeProfileId) {
      return res.status(400).json({ error: SHARED_MESSAGES.friendSelf });
    }
  }

  if (!selectContactForSync(req.params.id, activeProfileId)) {
    return res.status(404).json({ error: "Contact not found" });
  }
  // A replayed offline edit keeps only the fields nobody has edited since.
  const { editedAt, replayed } = requestEditTime(req);
  const kept = replayed
    ? newerFields(updates, fieldEditTimes(activeProfileId, "contact", req.params.id), editedAt)
    : updates;
  const built = buildUpdateClause(CONTACT_UPDATABLE_COLUMNS, kept);
  if (!built) {
    return res.json({ success: true, status: "no updates" });
  }

  db.transaction(() => {
    db.prepare(
      `UPDATE contacts SET ${built.setClause}, updatedAt = MAX(COALESCE(updatedAt, 0), ?) WHERE id = ? AND profileId = ?`,
    ).run(...built.values, editedAt, req.params.id, activeProfileId);
    recordFieldEdits(
      activeProfileId,
      "contact",
      req.params.id,
      editedFields(kept, CONTACT_UPDATABLE_COLUMNS),
      editedAt,
    );
    const row = selectContactForSync(req.params.id, activeProfileId);
    if (row) {
      recordServerSyncOperation({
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
  })();
  res.json({ success: true });
});

router.delete("/api/contacts/:id", authMiddleware, (req: AuthedRequest, res) => {
  const activeProfileId = req.profileId || "default";
  const row = selectContactForSync(req.params.id, activeProfileId);
  db.transaction(() => {
    const result = db
      .prepare("DELETE FROM contacts WHERE id = ? AND profileId = ?")
      .run(req.params.id, activeProfileId);
    if (row && result.changes > 0) {
      recordServerSyncOperation({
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
  })();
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
