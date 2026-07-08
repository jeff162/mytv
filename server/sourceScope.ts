/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Source rows live in one of two scopes per account:
//
//   - per-profile: the original behavior. The `profileId` column on a
//     source row is the active user's profile id, so each profile has
//     its own private list.
//   - household:   one shared list across every profile in the
//     account. Source rows use the literal sentinel string
//     `__household__` as their `profileId`. The column shape is
//     unchanged so all the existing `WHERE profileId = ?` queries
//     keep working — they just receive a different value.
//
// `getSourceScopeId(accountId, profileId)` is the single place that
// reads the account_settings flag and returns the right value. Use
// it everywhere a route would otherwise pass `req.profileId` to a
// source-table query.
//
// `getAccountSetting` / `setAccountSetting` wrap the JSON encoding
// for the same key/value table.

import { db } from "./db";
import type { AccountSettingRow } from "./db/types";

export const HOUSEHOLD_SOURCE_SCOPE_ID = "__household__";

export type AccountSettingKey =
  | "householdSources"
  | "enableAI"
  | "showRecommendations";

export function getAccountSetting<T = unknown>(accountId: string, key: AccountSettingKey, fallback: T): T {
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
  db.prepare(`
    INSERT INTO account_settings (accountId, key, value, updatedAt)
    VALUES (?, ?, ?, CURRENT_TIMESTAMP)
    ON CONFLICT(accountId, key) DO UPDATE SET value = excluded.value, updatedAt = CURRENT_TIMESTAMP
  `).run(accountId, key, encoded);
}

export function isHouseholdMode(accountId: string): boolean {
  // Household mode is only meaningful when the deployment treats
  // every profile in an account as the same group of people. Under
  // `AUTHORIZATION_REQUIRED=true` accounts are independent users,
  // so we ignore any stale `householdSources=true` row left over
  // from a prior local-mode install — source queries fall back to
  // per-profile scope. The settings route also masks the value on
  // the wire so the UI never offers to flip it.
  //
  // For fresh no-auth installs the default is `true`, seeded once at
  // schema bootstrap (`server/db.ts`); existing pre-feature accounts
  // have no row and so fall through to `false` here, which preserves
  // their per-profile source data.
  if (process.env.AUTHORIZATION_REQUIRED === 'true') return false;
  return getAccountSetting<boolean>(accountId, "householdSources", false) === true;
}

export function getSourceScopeId(accountId: string | undefined, profileId: string | undefined): string {
  if (accountId && isHouseholdMode(accountId)) return HOUSEHOLD_SOURCE_SCOPE_ID;
  return profileId ?? "";
}
