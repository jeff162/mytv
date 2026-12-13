/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Source rows live in one of two lists:
//
//   - the profile's own list: the `profileId` column on a source row is
//     the profile's id.
//   - the household list, shared by every profile that uses it: source
//     rows use the literal sentinel string `__household__` as their
//     `profileId`. The column shape is unchanged so all the existing
//     `WHERE profileId = ?` queries keep working; they just receive a
//     different value.
//
// Each profile chooses which list it uses (`profiles.useHouseholdSources`;
// joining and leaving are in server/services/householdSources.ts).
// `getSourceScopeId(profileId)` is the single place that reads
// the choice and returns the right value. Use it everywhere a route would
// otherwise pass `req.profileId` to a source-table query.

import { db } from "./db";
import type { ProfileRow } from "./db/types";

export const HOUSEHOLD_SOURCE_SCOPE_ID = "__household__";

/** Whether the profile uses the household list rather than its own. */
export function usesHouseholdSources(profileId: string): boolean {
  const row = db.prepare("SELECT useHouseholdSources FROM profiles WHERE id = ?").get(profileId) as
    Pick<ProfileRow, "useHouseholdSources"> | undefined;
  return row?.useHouseholdSources === 1;
}

export function getSourceScopeId(profileId: string | undefined): string {
  if (profileId && usesHouseholdSources(profileId)) {
    return HOUSEHOLD_SOURCE_SCOPE_ID;
  }
  return profileId ?? "";
}
