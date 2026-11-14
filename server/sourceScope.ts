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

export type AccountSettingKey = "householdSources" | "enableAI" | "showRecommendations";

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

export function isHouseholdMode(accountId: string): boolean {
  // For fresh installs the default is `true`, seeded once at schema
  // bootstrap (`server/db.ts`); existing pre-feature accounts have no
  // row and so fall through to `false` here, which preserves their
  // per-profile source data.
  return getAccountSetting<boolean>(accountId, "householdSources", false) === true;
}

export function getSourceScopeId(
  accountId: string | undefined,
  profileId: string | undefined,
): string {
  if (accountId && isHouseholdMode(accountId)) return HOUSEHOLD_SOURCE_SCOPE_ID;
  return profileId ?? "";
}
