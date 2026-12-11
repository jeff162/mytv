/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Creating a profile, shared by `POST /api/profiles` and a device adding
// its own profile with its data (`POST /api/sync/profiles`), so both
// accept the same fields and apply the same rules.

import crypto from "crypto";
import { db } from "../db";
import { HOUSEHOLD_SOURCE_SCOPE_ID } from "../sourceScope";
import { normalizeColor, normalizeInitials, randomProfileColor } from "../../src/lib/profileAvatar";

// Profile fields any client may see, since the profile list feeds the
// profile picker before anyone has chosen a profile. Columns are named,
// not `*`, so a new column stays private until added here.
export const PUBLIC_PROFILE_COLUMNS =
  "id, accountId, name, initials, color, originKind, originDeviceId, originDeviceName, createdAt";

export interface CreatedProfile {
  id: string;
  accountId: string;
  name: string;
  initials: string | null;
  color: string;
  originKind: "device" | "server";
  originDeviceId: string | null;
  originDeviceName: string | null;
}

/**
 * Reads a profile's picture fields from a request body (see
 * src/lib/profileAvatar.ts). A field left out is undefined; one present
 * but invalid is an error, so a client bug shows up rather than being
 * stored or silently dropped. `initials` may be null to take them from
 * the name again.
 */
export function readPictureFields(
  body: Record<string, unknown>,
):
  | { ok: true; initials: string | null | undefined; color: string | undefined }
  | { ok: false; error: string } {
  let initials: string | null | undefined;
  if (body.initials === null) {
    initials = null;
  } else if (body.initials !== undefined) {
    initials = typeof body.initials === "string" ? normalizeInitials(body.initials) : undefined;
    if (initials === undefined) {
      return { ok: false, error: "Initials must be at most 2 characters." };
    }
  }
  let color: string | undefined;
  if (body.color !== undefined) {
    color = typeof body.color === "string" ? normalizeColor(body.color) : undefined;
    if (color === undefined) {
      return { ok: false, error: "Color must be six hex digits." };
    }
  }
  return { ok: true, initials, color };
}

export function insertProfile(
  accountId: string,
  body: Record<string, unknown>,
): { ok: true; profile: CreatedProfile } | { ok: false; error: string } {
  const { id: requestedId, name, originKind, originDeviceId, originDeviceName } = body;
  if (typeof name !== "string" || !name.trim()) {
    return { ok: false, error: "Profile name is required." };
  }
  const picture = readPictureFields(body);
  if (!picture.ok) return picture;

  // Source rows use the household scope id where a profile id would go, so a
  // profile with that id would own the household's sources.
  if (requestedId === HOUSEHOLD_SOURCE_SCOPE_ID) {
    return { ok: false, error: "That profile id is reserved." };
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
  const initials = picture.initials ?? null;
  const color = picture.color ?? randomProfileColor();
  db.prepare(
    `
    INSERT INTO profiles (id, accountId, name, initials, color, originKind, originDeviceId, originDeviceName)
    VALUES (?, ?, ?, ?, ?, ?, ?, ?)
  `,
  ).run(
    id,
    accountId,
    name.trim(),
    initials,
    color,
    normalizedOriginKind,
    normalizedOriginDeviceId,
    normalizedOriginDeviceName,
  );
  return {
    ok: true,
    profile: {
      id,
      accountId,
      name: name.trim(),
      initials,
      color,
      originKind: normalizedOriginKind,
      originDeviceId: normalizedOriginDeviceId,
      originDeviceName: normalizedOriginDeviceName,
    },
  };
}
