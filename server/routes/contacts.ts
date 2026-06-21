/*
 * SPDX-License-Identifier: MIT
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import { Router } from "express";
import crypto from "crypto";
import { db } from "../db";
import { authMiddleware, type AuthedRequest } from "../auth";
import type { ContactRow, RecommendationRow } from "../db/types";

const router = Router();

// Suggest contact additions: comma-separated names that appear in
// the recommendations table but don't yet match an existing contact.
router.get("/api/contacts/suggestions", authMiddleware, (req: AuthedRequest, res) => {
  const recs = db.prepare("SELECT recommender FROM recommendations WHERE profileId = ? AND recommender IS NOT NULL AND recommender != ''").all(req.profileId) as Pick<RecommendationRow, 'recommender'>[];
  const contacts = db.prepare("SELECT name FROM contacts WHERE profileId = ?").all(req.profileId) as Pick<ContactRow, 'name'>[];

  const existingNames = new Set(contacts.map(c => c.name.toLowerCase().trim()));
  const suggestions = new Set<string>();

  recs.forEach(r => {
    if (!r.recommender) return;
    const names = r.recommender.split(',').map((n: string) => n.trim()).filter((n: string) => n);
    names.forEach((name: string) => {
      if (name && !existingNames.has(name.toLowerCase())) {
        suggestions.add(name);
      }
    });
  });

  res.json(Array.from(suggestions).sort());
});

router.get("/api/contacts", authMiddleware, (req: AuthedRequest, res) => {
  const contacts = db.prepare("SELECT * FROM contacts WHERE profileId = ? ORDER BY name ASC").all(req.profileId);
  res.json(contacts);
});

router.post("/api/contacts", authMiddleware, (req: AuthedRequest, res) => {
  // `friendProfileId` is the friend's profile id (the sender when a
  // share bundle arrives). Backward-compatible with offline-queued
  // requests that still use the old `profileId` field name.
  const { id: requestedId, name, friendProfileId, profileId, secret } = req.body;
  const friendId = friendProfileId ?? profileId ?? null;
  const id = typeof requestedId === 'string' && requestedId ? requestedId : crypto.randomUUID();
  db.prepare("INSERT INTO contacts (id, userId, profileId, name, friendProfileId, secret) VALUES (?, ?, ?, ?, ?, ?)")
    .run(id, req.accountId, req.profileId, name, friendId, secret);
  res.json({ id, name, friendProfileId: friendId, secret });
});

router.patch("/api/contacts/:id", authMiddleware, (req: AuthedRequest, res) => {
  // Only the display name is editable today. friendProfileId and
  // secret can't change without breaking incoming share decryption,
  // so re-adding the contact is the right path for that.
  const { name } = req.body as { name?: unknown };
  if (typeof name !== 'string' || !name.trim()) {
    return res.status(400).json({ error: "name is required and must be a non-empty string" });
  }
  const result = db
    .prepare("UPDATE contacts SET name = ?, updatedAt = CURRENT_TIMESTAMP WHERE id = ? AND profileId = ?")
    .run(name.trim(), req.params.id, req.profileId);
  if (result.changes === 0) {
    return res.status(404).json({ error: "Contact not found" });
  }
  res.json({ success: true });
});

router.delete("/api/contacts/:id", authMiddleware, (req: AuthedRequest, res) => {
  db.prepare("DELETE FROM contacts WHERE id = ? AND profileId = ?").run(req.params.id, req.profileId);
  res.json({ success: true });
});

export default router;
