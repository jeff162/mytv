/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import { apiRouter } from "../apiRouter";
import crypto from "crypto";
import { compactDatabase, db } from "../db";
import { authMiddleware, type AuthedRequest } from "../auth";
import { cleanupCachedImage } from "../imageCache";
import {
  fieldEditTimes,
  newerFields,
  recordFieldEdits,
  requestEditTime,
} from "../services/fieldEdits";
import { buildUpdateClause, PROFILE_UPDATABLE_COLUMNS } from "../updateClause";
import type { ProfileRow, RecommendationRow, ShowRow } from "../db/types";
import { deleteProfileRows } from "../services/profileDeletion";
import {
  insertProfile,
  PUBLIC_PROFILE_COLUMNS,
  readPictureFields,
} from "../services/profileCreation";

const router = apiRouter();

router.get("/api/profiles", authMiddleware, (req: AuthedRequest, res) => {
  const profiles = db
    .prepare(`SELECT ${PUBLIC_PROFILE_COLUMNS} FROM profiles WHERE accountId = ? ORDER BY name ASC`)
    .all(req.accountId);
  res.json(profiles);
});

router.post("/api/profiles", authMiddleware, (req: AuthedRequest, res) => {
  // The same create arriving again from an offline replay changes nothing.
  const requestedId = (req.body ?? {}).id;
  if (typeof requestedId === "string" && requestedId) {
    const existing = db
      .prepare(`SELECT ${PUBLIC_PROFILE_COLUMNS} FROM profiles WHERE id = ? AND accountId = ?`)
      .get(requestedId, req.accountId);
    if (existing) return res.json(existing);
  }
  const result = insertProfile(req.accountId!, req.body ?? {});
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

  if (Object.keys(changes).length === 0) {
    return res.status(400).json({ error: "No fields to update" });
  }
  // Devices edit these fields offline and sync them, newest edit winning
  // field by field (services/syncApplier.ts), so this edit counts as one.
  // One replayed from the web's offline queue keeps only the fields nobody
  // has edited since.
  const { editedAt, replayed } = requestEditTime(req);
  const kept = replayed
    ? newerFields(changes, fieldEditTimes(id, "profile", id), editedAt)
    : changes;
  const built = buildUpdateClause(PROFILE_UPDATABLE_COLUMNS, kept);
  if (built) {
    db.prepare(`UPDATE profiles SET ${built.setClause} WHERE id = ?`).run(...built.values, id);
    recordFieldEdits(id, "profile", id, Object.keys(kept), editedAt);
  }

  const updated = db.prepare(`SELECT ${PUBLIC_PROFILE_COLUMNS} FROM profiles WHERE id = ?`).get(id);
  res.json(updated);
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
