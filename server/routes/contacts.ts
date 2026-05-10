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
  const contacts = db.prepare("SELECT name FROM contacts WHERE userId = ?").all(req.accountId) as Pick<ContactRow, 'name'>[];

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
  const contacts = db.prepare("SELECT * FROM contacts WHERE userId = ? ORDER BY name ASC").all(req.accountId);
  res.json(contacts);
});

router.post("/api/contacts", authMiddleware, (req: AuthedRequest, res) => {
  // `friendProfileId` is the friend's profile id (the sender when a
  // share bundle arrives). Backward-compatible with offline-queued
  // requests that still use the old `profileId` field name.
  const { name, friendProfileId, profileId, secret } = req.body;
  const friendId = friendProfileId ?? profileId ?? null;
  const id = crypto.randomUUID();
  db.prepare("INSERT INTO contacts (id, userId, name, friendProfileId, secret) VALUES (?, ?, ?, ?, ?)")
    .run(id, req.accountId, name, friendId, secret);
  res.json({ id, name, friendProfileId: friendId, secret });
});

router.delete("/api/contacts/:id", authMiddleware, (req: AuthedRequest, res) => {
  db.prepare("DELETE FROM contacts WHERE id = ? AND userId = ?").run(req.params.id, req.accountId);
  res.json({ success: true });
});

export default router;
