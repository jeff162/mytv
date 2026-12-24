/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Who a household profile belongs to: the household, or one device
// (`ownerKind`, `ownerDeviceId`, `ownerDeviceName` on the profile). Only the
// device it belongs to can take it local (server/services/profileTakeLocal.ts),
// which removes it from the server and from the household's other devices.
//
//   - A profile belongs to the device that made it, or to the household when
//     it was made in the web app. The web app can give it to another device,
//     or back to the household: a profile made in the web app for someone who
//     then uses it on their phone, or one whose device was reset or replaced,
//     which comes back with a new id.
//   - Only a device the server has a record of for the profile can be given
//     it (`sync_devices`), so the device holds a copy to keep when it takes
//     the profile local. Its name is the one that record has, and follows
//     the device's name from then on (`renameProfileOwner`).
//   - Nothing is sent to the devices. Each reads the owner from the profile
//     list the next time it loads it, and the device the profile no longer
//     belongs to says so then (`SessionBootstrapService` in Flutter). Until
//     then it may still believe the profile is its own, which is why the
//     server checks the owner when a device takes a profile local, and the
//     registration then records who did.

import { db } from "../db";
import type { ProfileRow } from "../db/types";
import { PUBLIC_PROFILE_COLUMNS } from "./profileCreation";

export interface ProfileDevice {
  deviceId: string;
  name: string | null;
  lastSeenAt: number;
}

/**
 * The devices the server has a record of for [profileId], most recently
 * seen first. A device is forgotten once it has not synced the profile for
 * the active-device window (`purgeAcknowledgedSyncOperations` in
 * server/routes/sync.ts), and a device that removed the profile is still
 * listed until then, as the server is not told.
 */
export function profileDevices(profileId: string): ProfileDevice[] {
  return db
    .prepare(
      `
      SELECT deviceId, name, lastSeenAt FROM sync_devices
      WHERE profileId = ? ORDER BY lastSeenAt DESC
    `,
    )
    .all(profileId) as ProfileDevice[];
}

/**
 * Keeps the owner name on [deviceId]'s profiles the one it last synced with,
 * so a renamed device goes by its new name everywhere. Profiles of an earlier
 * install have another id and keep their name, which is how the app
 * recognizes them (`profileOwner` in Flutter).
 */
export function renameProfileOwner(deviceId: string, name: string): void {
  db.prepare(
    `UPDATE profiles SET ownerDeviceName = @name
     WHERE ownerKind = 'device' AND ownerDeviceId = @deviceId
       AND ownerDeviceName IS NOT @name`,
  ).run({ deviceId, name: name.trim() });
}

export type SetOwnerResult =
  { ok: true; profile: ProfileRow } | { ok: false; status: number; error: string };

/**
 * Gives [profileId] to the device [deviceId], or to the household when it is
 * null.
 */
export function setProfileOwner(profileId: string, deviceId: string | null): SetOwnerResult {
  return db.transaction((): SetOwnerResult => {
    if (!db.prepare("SELECT 1 FROM profiles WHERE id = ?").get(profileId)) {
      return { ok: false, status: 404, error: "Profile not found." };
    }
    if (deviceId === null) {
      db.prepare(
        `UPDATE profiles SET ownerKind = 'server', ownerDeviceId = NULL, ownerDeviceName = NULL
         WHERE id = ?`,
      ).run(profileId);
    } else {
      const device = db
        .prepare("SELECT name FROM sync_devices WHERE profileId = ? AND deviceId = ?")
        .get(profileId, deviceId) as { name: string | null } | undefined;
      if (!device) {
        return {
          ok: false,
          status: 400,
          error: "That device hasn't synced this profile recently.",
        };
      }
      db.prepare(
        `UPDATE profiles SET ownerKind = 'device', ownerDeviceId = ?, ownerDeviceName = ?
         WHERE id = ?`,
      ).run(deviceId, device.name?.trim() || null, profileId);
    }
    return {
      ok: true,
      profile: db
        .prepare(`SELECT ${PUBLIC_PROFILE_COLUMNS} FROM profiles WHERE id = ?`)
        .get(profileId) as ProfileRow,
    };
  })();
}
