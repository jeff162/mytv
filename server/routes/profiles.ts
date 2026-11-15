/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import { Router } from "express";
import crypto from "crypto";
import { compactDatabase, db } from "../db";
import { authMiddleware, type AuthedRequest } from "../auth";
import { cleanupCachedImage } from "../imageCache";
import { recordFieldEdits } from "../services/fieldEdits";
import { buildUpdateClause, PROFILE_UPDATABLE_COLUMNS } from "../updateClause";
import type { ProfileRow, RecommendationRow, ShowRow } from "../db/types";
import { deleteProfileRows } from "../services/profileDeletion";
import {
  insertProfile,
  PUBLIC_PROFILE_COLUMNS,
  readPictureFields,
} from "../services/profileCreation";

const router = Router();

router.get("/api/profiles", (req, res) => {
  const accountId = req.headers["x-account-id"] || "local";
  const profiles = db
    .prepare(`SELECT ${PUBLIC_PROFILE_COLUMNS} FROM profiles WHERE accountId = ? ORDER BY name ASC`)
    .all(accountId);
  res.json(profiles);
});

router.post("/api/profiles", (req, res) => {
  const accountId = (req.headers["x-account-id"] as string) || "local";
  const result = insertProfile(accountId, req.body ?? {});
  if (!result.ok) return res.status(400).json({ error: result.error });
  res.json(result.profile);
});

router.patch("/api/profiles/:id", authMiddleware, (req: AuthedRequest, res) => {
  const body = (req.body ?? {}) as Record<string, unknown>;
  const { id } = req.params;

  const profile = db.prepare("SELECT accountId FROM profiles WHERE id = ?").get(id) as
    Pick<ProfileRow, "accountId"> | undefined;
  if (!profile || profile.accountId !== req.accountId) {
    return res.status(403).json({ error: "Forbidden" });
  }

  const picture = readPictureFields(body);
  if (!picture.ok) return res.status(400).json({ error: picture.error });

  const changes: Record<string, unknown> = {};
  if (body.name !== undefined) {
    if (typeof body.name !== "string" || !body.name.trim()) {
      return res.status(400).json({ error: "Profile name is required." });
    }
    changes.name = body.name.trim();
  }
  if (picture.initials !== undefined) changes.initials = picture.initials;
  if (picture.color !== undefined) changes.color = picture.color;

  const built = buildUpdateClause(PROFILE_UPDATABLE_COLUMNS, changes);
  if (!built) return res.status(400).json({ error: "No fields to update" });

  db.prepare(`UPDATE profiles SET ${built.setClause} WHERE id = ?`).run(...built.values, id);
  // Devices edit these fields offline and sync them, newest edit winning
  // field by field (services/syncApplier.ts), so this edit counts as one.
  recordFieldEdits(id, "profile", id, Object.keys(changes), Date.now());

  const updated = db.prepare(`SELECT ${PUBLIC_PROFILE_COLUMNS} FROM profiles WHERE id = ?`).get(id);
  res.json(updated);
});

// Serves a profile's share secret only to a request acting as that
// profile. The server has no login, so this keeps each secret inside
// its own profile rather than truly private. The header is checked
// directly because `authMiddleware` falls back to the first profile
// when it is missing.
router.get("/api/profiles/:id/share-secret", authMiddleware, (req: AuthedRequest, res) => {
  if (req.headers["x-profile-id"] !== req.params.id) {
    return res.status(403).json({ error: "Forbidden" });
  }
  const row = db.prepare("SELECT shareSecret FROM profiles WHERE id = ?").get(req.params.id) as
    Pick<ProfileRow, "shareSecret"> | undefined;
  if (!row?.shareSecret) {
    return res.status(404).json({ error: "Profile not found" });
  }
  res.json({ shareSecret: row.shareSecret });
});

router.delete("/api/profiles/:id", authMiddleware, (req: AuthedRequest, res) => {
  const { id } = req.params;
  const profile = db.prepare("SELECT accountId FROM profiles WHERE id = ?").get(id) as
    Pick<ProfileRow, "accountId"> | undefined;
  if (!profile || profile.accountId !== req.accountId) {
    return res.status(403).json({ error: "Forbidden" });
  }

  const shows = db.prepare("SELECT posterUrl FROM shows WHERE profileId = ?").all(id) as Pick<
    ShowRow,
    "posterUrl"
  >[];
  const recs = db
    .prepare("SELECT posterUrl FROM recommendations WHERE profileId = ?")
    .all(id) as Pick<RecommendationRow, "posterUrl">[];
  const imagesToClean = [...shows.map((s) => s.posterUrl), ...recs.map((r) => r.posterUrl)].filter(
    Boolean,
  );

  deleteProfileRows(id);
  compactDatabase();
  imagesToClean.forEach(cleanupCachedImage);

  res.json({ success: true });
});

export default router;
