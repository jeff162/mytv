/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import { Router } from "express";
import crypto from "crypto";
import { db } from "../db";
import { authMiddleware, type AuthedRequest } from "../auth";
import { requireDeviceJoinPassword } from "../deviceJoinAuth";
import { cleanupCachedImage } from "../imageCache";
import type { ProfileRow, RecommendationRow, ShowRow } from "../db/types";

const router = Router();

// Generate up to 2 uppercase initials from a name. Used as the seed
// for DiceBear SVG avatars when creating or updating local profiles.
function getInitials(name: string): string {
  return name
    .split(" ")
    .filter(Boolean)
    .map((word) => word[0].toUpperCase())
    .join("")
    .slice(0, 2);
}

router.get("/api/profiles", (req, res) => {
  const accountId = req.headers["x-account-id"] || "local";
  const profiles = db
    .prepare("SELECT * FROM profiles WHERE accountId = ? ORDER BY name ASC")
    .all(accountId);
  res.json(profiles);
});

router.post("/api/profiles", (req, res) => {
  const accountId = (req.headers["x-account-id"] as string) || "local";
  const { id: requestedId, name, avatar, originKind, originDeviceId, originDeviceName } = req.body;
  if (typeof name !== "string" || !name.trim()) {
    return res.status(400).json({ error: "Profile name is required." });
  }

  const id = typeof requestedId === "string" && requestedId ? requestedId : crypto.randomUUID();
  const normalizedOriginKind = originKind === "device" ? "device" : "server";
  if (normalizedOriginKind === "device" && !requireDeviceJoinPassword(req, res)) return;

  const normalizedOriginDeviceId =
    normalizedOriginKind === "device" && typeof originDeviceId === "string" && originDeviceId
      ? originDeviceId
      : null;
  const normalizedOriginDeviceName =
    normalizedOriginKind === "device" &&
    typeof originDeviceName === "string" &&
    originDeviceName.trim()
      ? originDeviceName.trim()
      : null;
  const bgColors = ["ad1457", "6a1b9a", "283593", "0277bd", "00695c", "2e7d32", "ef6c00", "37474f"];
  const randomColor = bgColors[Math.floor(Math.random() * bgColors.length)];
  const initials = getInitials(name);
  const avatarUrl =
    avatar ||
    `https://api.dicebear.com/7.x/initials/svg?seed=${encodeURIComponent(initials)}&backgroundColor=${randomColor}`;
  const avatarProxy = avatarUrl.includes("/api/image-proxy")
    ? avatarUrl
    : `/api/image-proxy?url=${encodeURIComponent(avatarUrl)}`;
  db.prepare(
    `
    INSERT INTO profiles (id, accountId, name, avatar, originKind, originDeviceId, originDeviceName)
    VALUES (?, ?, ?, ?, ?, ?, ?)
  `,
  ).run(
    id,
    accountId,
    name.trim(),
    avatarProxy,
    normalizedOriginKind,
    normalizedOriginDeviceId,
    normalizedOriginDeviceName,
  );
  res.json({
    id,
    accountId,
    name: name.trim(),
    avatar: avatarProxy,
    originKind: normalizedOriginKind,
    originDeviceId: normalizedOriginDeviceId,
    originDeviceName: normalizedOriginDeviceName,
  });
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
    const bgColors = [
      "ad1457",
      "6a1b9a",
      "283593",
      "0277bd",
      "00695c",
      "2e7d32",
      "ef6c00",
      "37474f",
    ];
    const color = bgColors[Math.floor(Math.random() * bgColors.length)];

    // Use provided initials, or calculate from new/existing name
    let finalInitials = initials;
    if (!finalInitials && name) {
      finalInitials = getInitials(name);
    }

    if (finalInitials) {
      const avatarUrl = `https://api.dicebear.com/7.x/initials/svg?seed=${encodeURIComponent(finalInitials)}&backgroundColor=${color}`;
      newAvatarProxy = `/api/image-proxy?url=${encodeURIComponent(avatarUrl)}`;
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

  const updated = db.prepare("SELECT * FROM profiles WHERE id = ?").get(id);
  res.json(updated);
});

router.delete("/api/profiles/:id", authMiddleware, (req: AuthedRequest, res) => {
  const { id } = req.params;
  const profile = db.prepare("SELECT accountId, avatar FROM profiles WHERE id = ?").get(id) as
    | Pick<ProfileRow, "accountId" | "avatar">
    | undefined;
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

  db.prepare("DELETE FROM shows WHERE profileId = ?").run(id);
  db.prepare("DELETE FROM recommendations WHERE profileId = ?").run(id);
  // Contacts moved to profile-scope in v12; deleting a profile
  // removes its friends list (along with any per-friend secrets
  // that only made sense in that profile's context).
  db.prepare("DELETE FROM contacts WHERE profileId = ?").run(id);
  db.prepare("DELETE FROM profiles WHERE id = ?").run(id);

  imagesToClean.forEach(cleanupCachedImage);

  res.json({ success: true });
});

export default router;
