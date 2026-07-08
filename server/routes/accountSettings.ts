/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Account-level preferences. The first three keys hosted here are
// `householdSources`, `enableAI`, and `showRecommendations` — see
// `server/sourceScope.ts` for the full key list.
//
// `householdSources` has side effects on the sources table, but
// neither direction destroys per-profile data:
//   - off → on: COPY the active profile's sources into the household
//     scope (`profileId = '__household__'`, new UUIDs, intra-set
//     alias / provider links remapped). Every profile's per-profile
//     rows stay in place — they're simply not consulted while
//     household mode is on, and reappear when it's turned off again.
//     Any prior household-scope rows are cleared first so the new
//     snapshot is the source of truth.
//   - on → off: delete the household-scope rows. Per-profile lists
//     resurface untouched. Re-enabling later reseeds household scope
//     from whatever profile is active at that point.
//
// Trade-off: per-profile lists can go stale while household mode is
// on (the user isn't editing them), and edits made to the household
// list don't propagate back to per-profile rows on disable. The
// upside is that toggling the switch can never erase work — the only
// data the on→off→on cycle drops is the prior household snapshot,
// which is itself derived state.
//
// The other two settings are pure key/value writes today; they live
// here so all "stuff in the backup but not per-profile" preferences
// are managed through one endpoint.

import { Router } from "express";
import crypto from "crypto";
import { db } from "../db";
import { authMiddleware, type AuthedRequest } from "../auth";
import {
  HOUSEHOLD_SOURCE_SCOPE_ID,
  getAccountSetting,
  isHouseholdMode,
  setAccountSetting,
  type AccountSettingKey,
} from "../sourceScope";
import type { SourceRow } from "../db/types";

const router = Router();

const KNOWN_KEYS: AccountSettingKey[] = ["householdSources", "enableAI", "showRecommendations"];

// Household mode assumes everyone using the account is part of the
// same group (same physical household, sharing one library instance).
// When `AUTHORIZATION_REQUIRED=true` the deployment is multi-tenant
// — distinct Google accounts each create their own profiles, so
// "share sources across profiles" stops being a sensible default.
// We hard-disable the toggle in that mode: GET masks it to false,
// PUT rejects any attempt to enable it.
function isHouseholdAvailable(): boolean {
  return process.env.AUTHORIZATION_REQUIRED !== 'true';
}

router.get("/api/account-settings", authMiddleware, (req: AuthedRequest, res) => {
  try {
    const accountId = req.accountId!;
    const householdAvailable = isHouseholdAvailable();
    const out = {
      householdSources: householdAvailable
        ? getAccountSetting<boolean>(accountId, "householdSources", false)
        : false,
      enableAI: getAccountSetting<boolean>(accountId, "enableAI", true),
      showRecommendations: getAccountSetting<boolean>(accountId, "showRecommendations", true),
      householdAvailable,
    };
    res.json(out);
  } catch (e) {
    res.status(500).json({ error: e instanceof Error ? e.message : String(e) });
  }
});

router.put("/api/account-settings", authMiddleware, (req: AuthedRequest, res) => {
  const accountId = req.accountId!;
  const profileId = req.profileId!;
  const body = (req.body ?? {}) as Partial<Record<AccountSettingKey, boolean>>;

  try {
    if ('householdSources' in body && body.householdSources === true && !isHouseholdAvailable()) {
      return res.status(400).json({ error: "Household sources are not available when authorization is required." });
    }

    db.transaction(() => {
      for (const key of KNOWN_KEYS) {
        if (!(key in body)) continue;
        const next = body[key] === true;

        if (key === "householdSources") {
          const current = isHouseholdMode(accountId);
          if (current === next) continue;
          if (next) {
            promoteToHousehold(accountId, profileId);
          } else {
            demoteToPerProfile(accountId);
          }
        }

        setAccountSetting(accountId, key, next);
      }
    })();

    res.json({ success: true });
  } catch (e) {
    console.error("[ERROR] PUT /api/account-settings:", e);
    res.status(500).json({ error: e instanceof Error ? e.message : String(e) });
  }
});

// off → on: COPY the active profile's sources into the household
// scope. Per-profile rows are left in place across every profile,
// so toggling back later restores each profile's original list.
function promoteToHousehold(accountId: string, activeProfileId: string): void {
  // Clear any leftover household rows from a previous enable so the
  // new snapshot replaces them rather than merging.
  db.prepare("DELETE FROM sources WHERE userId = ? AND profileId = ?")
    .run(accountId, HOUSEHOLD_SOURCE_SCOPE_ID);

  const activeSources = db.prepare(`
    SELECT * FROM sources WHERE userId = ? AND profileId = ?
  `).all(accountId, activeProfileId) as SourceRow[];

  if (activeSources.length === 0) return;

  // New UUIDs in the household copy so the per-profile originals
  // keep their ids (shows.service / show_recommenders references and
  // anything else holding a source id stay valid). Intra-set
  // alias / provider links are remapped to the new ids; orphan
  // links to sources outside this snapshot become null.
  const idMap = new Map<string, string>();
  for (const src of activeSources) idMap.set(src.id, crypto.randomUUID());

  const insert = db.prepare(`
    INSERT INTO sources (id, userId, profileId, name, type, isActive, networkName, aliasForSourceId, providedBySourceId, suspendedAt, updatedAt)
    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, CURRENT_TIMESTAMP)
  `);

  for (const src of activeSources) {
    insert.run(
      idMap.get(src.id),
      accountId,
      HOUSEHOLD_SOURCE_SCOPE_ID,
      src.name,
      src.type,
      src.isActive,
      src.networkName,
      src.aliasForSourceId ? (idMap.get(src.aliasForSourceId) ?? null) : null,
      src.providedBySourceId ? (idMap.get(src.providedBySourceId) ?? null) : null,
      src.suspendedAt,
    );
  }
}

// on → off: drop the household-scope rows. Per-profile rows were
// preserved when household mode was enabled, so each profile's list
// reappears automatically once the setting flips. We deliberately do
// not push the household list out to per-profile rows — that's
// recoverable manually if the user wants it, and folding it in here
// would silently overwrite per-profile edits people may have made
// before turning household mode on.
function demoteToPerProfile(accountId: string): void {
  db.prepare("DELETE FROM sources WHERE userId = ? AND profileId = ?")
    .run(accountId, HOUSEHOLD_SOURCE_SCOPE_ID);
}

export default router;
