/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Taking a household profile local: the device it belongs to keeps it as a
// private profile, and the server keeps only its identity, for household
// sends (server/services/privateProfiles.ts).
//
//   - Only the device the profile belongs to may, as recorded on it
//     (`ownerKind`, `ownerDeviceId`). That is the device that made it, unless
//     the web app gave it to another (server/services/profileOwner.ts). A
//     profile that is unowned has no device to fall back to, and
//     a device reset or replaced since has a new id, so its profiles stay on
//     the server until the web app gives them to it again.
//   - In one transaction the profile's rows go, as deleting it does, and
//     its registration takes its place, so household sends to and from it
//     never stop. The sends already waiting stay with it. So does its use
//     of the household source list, before an unused list is dropped, or
//     taking the list's last user local would delete it.
//   - The registration records the device that took it local
//     (`takenLocalBy`), which is how the household's other devices tell this
//     from a deletion: they drop their copy only when it names another
//     device. A registration alone does not say so, because a device that
//     keeps its copy of a deleted profile registers it under the same id,
//     and the others should keep theirs too, in case the deletion was a
//     mistake. A device's own record of the owner cannot decide it either,
//     since the web app may have given the profile to another device while
//     it was away.
//
// The device syncs the profile first and makes it private on its own once
// this succeeds. See docs/architecture.md, _Local-First Sync Model_.

import { db } from "../db";
import type { PrivateProfileRow, ProfileRow } from "../db/types";
import { registerPrivateProfile, setPrivateHouseholdUse } from "./privateProfiles";
import { deleteProfileRows } from "./profileDeletion";

export type TakeLocalResult =
  { ok: true; profile: PrivateProfileRow } | { ok: false; status: number; error: string };

export function takeProfileLocal(profileId: string, deviceId: string): TakeLocalResult {
  return db.transaction((): TakeLocalResult => {
    const profile = db.prepare("SELECT * FROM profiles WHERE id = ?").get(profileId) as
      ProfileRow | undefined;
    if (!profile) return { ok: false, status: 404, error: "This profile isn't on this server." };
    if (profile.ownerKind !== "device" || profile.ownerDeviceId !== deviceId) {
      return {
        ok: false,
        status: 403,
        error: "Only the device this profile belongs to can make it local.",
      };
    }
    deleteProfileRows(profileId, { keepWaitingSends: true });
    // Before the registration, which would drop a list nobody uses.
    setPrivateHouseholdUse(profileId, deviceId, profile.useHouseholdSources === 1);
    const registered = registerPrivateProfile(profileId, {
      name: profile.name,
      initials: profile.initials,
      color: profile.color ?? undefined,
      ownerDeviceName: profile.ownerDeviceName,
      deviceId,
      useHouseholdSources: profile.useHouseholdSources === 1,
    });
    // Its picture was valid on the profile, so this would mean a bug; the
    // transaction is undone rather than leave the profile half gone.
    if (!registered.ok) throw new Error(registered.error);
    db.prepare("UPDATE private_profiles SET takenLocalBy = ? WHERE id = ?").run(
      deviceId,
      profileId,
    );
    return {
      ok: true,
      profile: db
        .prepare("SELECT * FROM private_profiles WHERE id = ?")
        .get(profileId) as PrivateProfileRow,
    };
  })();
}

/**
 * Whether [profileId] was taken local, registered as private, and the device
 * that took it local when the registration records one.
 */
export function takenLocal(profileId: string): {
  takenLocal: boolean;
  takenLocalBy: string | null;
} {
  const row = db
    .prepare("SELECT takenLocalBy FROM private_profiles WHERE id = ?")
    .get(profileId) as Pick<PrivateProfileRow, "takenLocalBy"> | undefined;
  return { takenLocal: Boolean(row), takenLocalBy: row?.takenLocalBy ?? null };
}
