/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import { Router } from "express";
import crypto from "crypto";
import { compactDatabase, db } from "../db";
import { authMiddleware, type AuthedRequest } from "../auth";
import { cleanupCachedImage } from "../imageCache";
import type { ProfileRow, RecommendationRow, ShowRow } from "../db/types";
import { deleteProfileRows } from "../services/profileDeletion";
import { getInitials, initialsAvatarProxy, insertProfile } from "../services/profileCreation";

const router = Router();

// Profile fields any client may see. The profile list feeds the
// profile picker, so the share secret is left out and served only to
// its own profile by `/api/profiles/:id/share-secret`. Columns are
// named, not `*`, so a new column stays private until added here.
const PUBLIC_PROFILE_COLUMNS =
  "id, accountId, name, avatar, originKind, originDeviceId, originDeviceName, createdAt";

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
  const { name, avatar, initials } = req.body;
  const { id } = req.params;

  // Only verify account owner:
  const profile = db
    .prepare("SELECT accountId, name, avatar FROM profiles WHERE id = ?")
    .get(id) as Pick<ProfileRow, "accountId" | "name" | "avatar"> | undefined;
  if (!profile || profile.accountId !== req.accountId) {
    return res.status(403).json({ error: "Forbidden" });
  }

  const updates: any[] = [];
  const fields: string[] = [];

  if (name) {
    fields.push("name = ?");
    updates.push(name.trim());
  }

  let newAvatarProxy: string | null = null;
  if (avatar) {
    newAvatarProxy = avatar.includes("/api/image-proxy")
      ? avatar
      : `/api/image-proxy?url=${encodeURIComponent(avatar)}`;
    fields.push("avatar = ?");
    updates.push(newAvatarProxy);
  } else if (initials || (name && name !== profile.name)) {
    // If initials provided OR name changed without specific initials, update the avatar
    const finalInitials = initials || (name ? getInitials(name) : "");
    if (finalInitials) {
      newAvatarProxy = initialsAvatarProxy(finalInitials);
      fields.push("avatar = ?");
      updates.push(newAvatarProxy);
    }
  }

  if (fields.length === 0) return res.status(400).json({ error: "No fields to update" });

  const stmt = db.prepare(`UPDATE profiles SET ${fields.join(", ")} WHERE id = ?`);
  stmt.run(...updates, id);

  if (newAvatarProxy && profile.avatar && profile.avatar !== newAvatarProxy) {
    cleanupCachedImage(profile.avatar);
  }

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
  const profile = db.prepare("SELECT accountId, avatar FROM profiles WHERE id = ?").get(id) as
    Pick<ProfileRow, "accountId" | "avatar"> | undefined;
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
  const imagesToClean = [
    profile.avatar,
    ...shows.map((s) => s.posterUrl),
    ...recs.map((r) => r.posterUrl),
  ].filter(Boolean);

  deleteProfileRows(id);
  compactDatabase();
  imagesToClean.forEach(cleanupCachedImage);

  res.json({ success: true });
});

export default router;
