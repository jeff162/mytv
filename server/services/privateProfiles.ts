/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Private profiles registered on the server by identity only (name,
// picture and the device's name), so household sends reach them and they
// can send. Their data stays on their device: nothing else is stored
// under their id, sync refuses them like any profile the server lacks,
// and a send to one is accepted on its device. See _Household sends for
// private profiles_ in docs/architecture.md.

import { db } from "../db";
import type { PrivateProfileRow } from "../db/types";
import { readPictureFields } from "./profileCreation";

export type RegistrationResult =
  { ok: true; profile: PrivateProfileRow } | { ok: false; status: number; error: string };

/**
 * Registers a private profile, or updates its registration. Repeating it
 * is safe, so a device sends it whenever it connects. Refused for a
 * household profile's id, which would otherwise be listed twice.
 */
export function registerPrivateProfile(
  accountId: string,
  profileId: string,
  body: Record<string, unknown>,
): RegistrationResult {
  const { name, originDeviceName } = body;
  if (typeof name !== "string" || !name.trim()) {
    return { ok: false, status: 400, error: "Profile name is required." };
  }
  const picture = readPictureFields(body);
  if (!picture.ok) return { ok: false, status: 400, error: picture.error };
  const deviceName =
    typeof originDeviceName === "string" && originDeviceName.trim()
      ? originDeviceName.trim()
      : null;

  return db.transaction((): RegistrationResult => {
    if (db.prepare("SELECT id FROM profiles WHERE id = ?").get(profileId)) {
      return {
        ok: false,
        status: 409,
        error: "This profile is on the server, so it isn't private.",
      };
    }
    db.prepare(
      `
      INSERT INTO private_profiles (id, accountId, name, initials, color, originDeviceName)
      VALUES (?, ?, ?, ?, ?, ?)
      ON CONFLICT(id) DO UPDATE SET
        name = excluded.name, initials = excluded.initials, color = excluded.color,
        originDeviceName = excluded.originDeviceName
    `,
    ).run(
      profileId,
      accountId,
      name.trim(),
      picture.initials ?? null,
      // Null draws the default color, as on the device.
      picture.color ?? null,
      deviceName,
    );
    const profile = db
      .prepare("SELECT * FROM private_profiles WHERE id = ?")
      .get(profileId) as PrivateProfileRow;
    return { ok: true, profile };
  })();
}

/**
 * Removes a registration and the sends waiting to or from it, as deleting
 * a profile does. Returns whether there was one. A device that still has
 * the profile registers it again when it next connects.
 */
export function unregisterPrivateProfile(accountId: string, profileId: string): boolean {
  return db.transaction(() => {
    const removed = db
      .prepare("DELETE FROM private_profiles WHERE id = ? AND accountId = ?")
      .run(profileId, accountId);
    if (removed.changes === 0) return false;
    db.prepare(
      "DELETE FROM pending_recommendations WHERE senderProfileId = ? OR recipientProfileId = ?",
    ).run(profileId, profileId);
    return true;
  })();
}
