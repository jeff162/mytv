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
//
// A private profile can use the household source list, which is shared by
// definition, so its device registers that choice too and may sync that
// list alone. The choice is kept per device (`private_household_users`, a
// row for each copy that uses the list), because several devices can hold a
// private copy under one id, each with its own choice.

import { db } from "../db";
import type { PrivateProfileRow } from "../db/types";
import { dropHouseholdSourcesIfUnused, householdSourcesInUse } from "./householdSources";
import { readPictureFields } from "./profileCreation";

export interface PrivateProfileRegistration extends PrivateProfileRow {
  /** Whether this device's copy uses the household list, as now stored. */
  useHouseholdSources: boolean;
  /**
   * Whether anything besides this copy uses the household list. False with
   * `useHouseholdSources` false for a device that asked to use it means the
   * list is gone.
   */
  householdSourcesInUse: boolean;
}

export type RegistrationResult =
  { ok: true; profile: PrivateProfileRegistration } | { ok: false; status: number; error: string };

/**
 * Registers a private profile, or updates its registration. Repeating it
 * is safe, so a device sends it whenever it connects. Refused for a
 * household profile's id, which would otherwise be listed twice.
 *
 * Asking to use the household list is granted only while the list has a
 * user, this copy included. A list that is gone would otherwise look empty,
 * and the device would replace its copy with nothing.
 */
export function registerPrivateProfile(
  profileId: string,
  body: Record<string, unknown>,
): RegistrationResult {
  const { name, ownerDeviceName } = body;
  const deviceId = typeof body.deviceId === "string" ? body.deviceId : "";
  if (!deviceId) return { ok: false, status: 400, error: "deviceId is required." };
  if (typeof name !== "string" || !name.trim()) {
    return { ok: false, status: 400, error: "Profile name is required." };
  }
  const picture = readPictureFields(body);
  if (!picture.ok) return { ok: false, status: 400, error: picture.error };
  const deviceName =
    typeof ownerDeviceName === "string" && ownerDeviceName.trim() ? ownerDeviceName.trim() : null;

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
      INSERT INTO private_profiles (id, name, initials, color, ownerDeviceName)
      VALUES (?, ?, ?, ?, ?)
      ON CONFLICT(id) DO UPDATE SET
        name = excluded.name, initials = excluded.initials, color = excluded.color,
        ownerDeviceName = excluded.ownerDeviceName
    `,
    ).run(
      profileId,
      name.trim(),
      picture.initials ?? null,
      // Null draws the default color, as on the device.
      picture.color ?? null,
      deviceName,
    );
    const profile = db
      .prepare("SELECT * FROM private_profiles WHERE id = ?")
      .get(profileId) as PrivateProfileRow;
    const useHouseholdSources = body.useHouseholdSources === true && householdSourcesInUse();
    setPrivateHouseholdUse(profileId, deviceId, useHouseholdSources);
    dropHouseholdSourcesIfUnused();
    return {
      ok: true,
      profile: {
        ...profile,
        useHouseholdSources,
        householdSourcesInUse: householdSourcesInUse(profileId, deviceId),
      },
    };
  })();
}

/** Records whether a device's copy of a private profile uses the household list. */
export function setPrivateHouseholdUse(profileId: string, deviceId: string, uses: boolean): void {
  db.prepare(
    uses
      ? "INSERT OR IGNORE INTO private_household_users (privateProfileId, deviceId) VALUES (?, ?)"
      : "DELETE FROM private_household_users WHERE privateProfileId = ? AND deviceId = ?",
  ).run(profileId, deviceId);
}

/**
 * Forgets a private profile's registration, for one removed or now on the
 * server. Returns whether there was one. Call inside a transaction.
 */
export function deleteRegistration(profileId: string): boolean {
  db.prepare("DELETE FROM private_household_users WHERE privateProfileId = ?").run(profileId);
  return db.prepare("DELETE FROM private_profiles WHERE id = ?").run(profileId).changes > 0;
}

/**
 * Removes a registration and the sends waiting to or from it, as deleting
 * a profile does, and the household source list if that was its last user.
 * Returns whether there was one. A device that still has the profile
 * registers it again when it next connects.
 *
 * With [deviceId], the device deleting its copy, the registration stays
 * while another device's copy uses the household list, which would
 * otherwise go from under it.
 */
export function unregisterPrivateProfile(profileId: string, deviceId?: string): boolean {
  return db.transaction(() => {
    if (deviceId) {
      setPrivateHouseholdUse(profileId, deviceId, false);
      const usedElsewhere = db
        .prepare("SELECT 1 FROM private_household_users WHERE privateProfileId = ?")
        .get(profileId);
      if (usedElsewhere) return true;
    }
    if (!deleteRegistration(profileId)) return false;
    dropHouseholdSourcesIfUnused();
    db.prepare(
      "DELETE FROM pending_recommendations WHERE senderProfileId = ? OR recipientProfileId = ?",
    ).run(profileId, profileId);
    return true;
  })();
}
