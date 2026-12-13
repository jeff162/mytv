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
// `getSourceScopeId(accountId, profileId)` is the single place that reads
// the choice and returns the right value. Use it everywhere a route would
// otherwise pass `req.profileId` to a source-table query.
//
// `getAccountSetting` / `setAccountSetting` wrap the JSON encoding for the
// account_settings key/value table.

import { db } from "./db";
import type { AccountSettingRow, ProfileRow } from "./db/types";

export const HOUSEHOLD_SOURCE_SCOPE_ID = "__household__";

export type AccountSettingKey = "showRecommendations";

export function getAccountSetting<T = unknown>(
  accountId: string,
  key: AccountSettingKey,
  fallback: T,
): T {
  const row = db
    .prepare("SELECT value FROM account_settings WHERE accountId = ? AND key = ?")
    .get(accountId, key) as Pick<AccountSettingRow, "value"> | undefined;
  if (!row || row.value == null) return fallback;
  try {
    return JSON.parse(row.value) as T;
  } catch {
    return fallback;
  }
}

export function setAccountSetting(accountId: string, key: AccountSettingKey, value: unknown): void {
  const encoded = JSON.stringify(value);
  db.prepare(
    `
    INSERT INTO account_settings (accountId, key, value, updatedAt)
    VALUES (?, ?, ?, ?)
    ON CONFLICT(accountId, key) DO UPDATE SET value = excluded.value, updatedAt = excluded.updatedAt
  `,
  ).run(accountId, key, encoded, Date.now());
}

/** Whether the profile uses the household list rather than its own. */
export function usesHouseholdSources(accountId: string, profileId: string): boolean {
  const row = db
    .prepare("SELECT useHouseholdSources FROM profiles WHERE id = ? AND accountId = ?")
    .get(profileId, accountId) as Pick<ProfileRow, "useHouseholdSources"> | undefined;
  return row?.useHouseholdSources === 1;
}

export function getSourceScopeId(
  accountId: string | undefined,
  profileId: string | undefined,
): string {
  if (accountId && profileId && usesHouseholdSources(accountId, profileId)) {
    return HOUSEHOLD_SOURCE_SCOPE_ID;
  }
  return profileId ?? "";
}
