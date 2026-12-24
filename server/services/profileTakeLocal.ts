/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Taking a household profile local: the device that made it keeps it as a
// private profile, and the server keeps only its identity, for household
// sends (server/services/privateProfiles.ts).
//
//   - Only the device that made the profile may, as recorded on it
//     (`originKind`, `originDeviceId`). A profile made in the web app has
//     no device to fall back to, and a device reset or replaced since has
//     a new id, so its old profiles stay on the server.
//   - In one transaction the profile's rows go, as deleting it does, and
//     its registration takes its place, so household sends to and from it
//     never stop. The sends already waiting stay with it.
//   - The registration is also how the household's other devices tell this
//     from a deletion: a profile they hold that the server lists no longer
//     but has registered under the same id was taken local, so they drop
//     their copy rather than keep it as private, as they do for one that
//     only disappears (in case that was a mistake). A profile always
//     private was never on the server, so no other device holds it.
//
// The device syncs the profile first and makes it private on its own once
// this succeeds. See docs/architecture.md, _Local-First Sync Model_.

import { db } from "../db";
import type { PrivateProfileRow, ProfileRow } from "../db/types";
import { dropHouseholdSourcesIfUnused } from "./householdSources";
import { registerPrivateProfile } from "./privateProfiles";
import { deleteProfileRows } from "./profileDeletion";

export type TakeLocalResult =
  { ok: true; profile: PrivateProfileRow } | { ok: false; status: number; error: string };

export function takeProfileLocal(profileId: string, deviceId: string): TakeLocalResult {
  return db.transaction((): TakeLocalResult => {
    const profile = db.prepare("SELECT * FROM profiles WHERE id = ?").get(profileId) as
      ProfileRow | undefined;
    if (!profile) return { ok: false, status: 404, error: "This profile isn't on this server." };
    if (profile.originKind !== "device" || profile.originDeviceId !== deviceId) {
      return {
        ok: false,
        status: 403,
        error: "Only the device that made this profile can make it local.",
      };
    }
    deleteProfileRows(profileId, { keepWaitingSends: true });
    dropHouseholdSourcesIfUnused();
    const registered = registerPrivateProfile(profileId, {
      name: profile.name,
      initials: profile.initials,
      color: profile.color ?? undefined,
      originDeviceName: profile.originDeviceName,
    });
    // Its picture was valid on the profile, so this would mean a bug; the
    // transaction is undone rather than leave the profile half gone.
    if (!registered.ok) throw new Error(registered.error);
    return registered;
  })();
}

/** Whether [profileId] was taken local: registered as private. */
export function takenLocal(profileId: string): boolean {
  return Boolean(db.prepare("SELECT 1 FROM private_profiles WHERE id = ?").get(profileId));
}
