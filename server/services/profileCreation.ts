/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Creating a profile, shared by `POST /api/profiles` and a device adding
// its own profile with its data (`POST /api/sync/profiles`), so both
// accept the same fields and apply the same rules.

import crypto from "crypto";
import { db } from "../db";
import { isShareSecret, newShareSecret } from "../shareSecret";

export interface CreatedProfile {
  id: string;
  accountId: string;
  name: string;
  avatar: string;
  originKind: "device" | "server";
  originDeviceId: string | null;
  originDeviceName: string | null;
}

/** Up to 2 uppercase initials from a name, the seed for a default avatar. */
export function getInitials(name: string): string {
  return name
    .split(" ")
    .filter(Boolean)
    .map((word) => word[0].toUpperCase())
    .join("")
    .slice(0, 2);
}

/** A DiceBear initials avatar in a random colour, through the image proxy. */
export function initialsAvatarProxy(initials: string): string {
  const bgColors = ["ad1457", "6a1b9a", "283593", "0277bd", "00695c", "2e7d32", "ef6c00", "37474f"];
  const color = bgColors[Math.floor(Math.random() * bgColors.length)];
  const avatarUrl = `https://api.dicebear.com/7.x/initials/svg?seed=${encodeURIComponent(initials)}&backgroundColor=${color}`;
  return `/api/image-proxy?url=${encodeURIComponent(avatarUrl)}`;
}

export function insertProfile(
  accountId: string,
  body: Record<string, unknown>,
): { ok: true; profile: CreatedProfile } | { ok: false; error: string } {
  const {
    id: requestedId,
    name,
    avatar,
    originKind,
    originDeviceId,
    originDeviceName,
    shareSecret,
  } = body;
  if (typeof name !== "string" || !name.trim()) {
    return { ok: false, error: "Profile name is required." };
  }
  // A profile made on a device brings the secret it already uses, so
  // friends it invited keep working once the profile is on the server.
  if (shareSecret !== undefined && !isShareSecret(shareSecret)) {
    return { ok: false, error: "Share secret must be 8 letters or digits." };
  }

  const id = typeof requestedId === "string" && requestedId ? requestedId : crypto.randomUUID();
  const normalizedOriginKind = originKind === "device" ? "device" : "server";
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
  const avatarProxy =
    typeof avatar === "string" && avatar
      ? avatar.includes("/api/image-proxy")
        ? avatar
        : `/api/image-proxy?url=${encodeURIComponent(avatar)}`
      : initialsAvatarProxy(getInitials(name));
  db.prepare(
    `
    INSERT INTO profiles (id, accountId, name, avatar, originKind, originDeviceId, originDeviceName, shareSecret)
    VALUES (?, ?, ?, ?, ?, ?, ?, ?)
  `,
  ).run(
    id,
    accountId,
    name.trim(),
    avatarProxy,
    normalizedOriginKind,
    normalizedOriginDeviceId,
    normalizedOriginDeviceName,
    shareSecret ?? newShareSecret(),
  );
  return {
    ok: true,
    profile: {
      id,
      accountId,
      name: name.trim(),
      avatar: avatarProxy,
      originKind: normalizedOriginKind,
      originDeviceId: normalizedOriginDeviceId,
      originDeviceName: normalizedOriginDeviceName,
    },
  };
}
