/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Sync generations: a restore or wipe on the server (Replace import,
// Delete All My Data) changes rows directly instead of through sync
// operations, so devices cannot catch up by pulling. Instead it raises
// the generation of what it replaced:
//
//   - a profile's data (its shows, recommendations, friends and its own
//     source list), keyed by the profile id;
//   - the household source list, keyed by HOUSEHOLD_SOURCE_SCOPE_ID.
//
// Devices send the generations they last synced against. A device whose
// number differs has its queued changes for that scope refused, and asks
// its user whether to reload from the server or keep its copy apart. The
// web app's offline queue sends them as headers (refuseReplayAfterRestore),
// and a refused change is dropped and reported: the web app keeps no copy
// of its own to keep apart.
//
// Generations only go up. They live in their own table, which no backup
// carries, so restoring a backup cannot bring an old number back. A
// database file restored from an older copy can, which is why devices
// treat any difference as a reset. A scope with no row is generation 0.

import type { NextFunction, Request, Response } from "express";
import { db } from "../db";
import { HOUSEHOLD_SOURCE_SCOPE_ID, isHouseholdMode } from "../sourceScope";
import {
  HOUSEHOLD_GENERATION_HEADER,
  PROFILE_GENERATION_HEADER,
} from "../../src/lib/replayHeaders";

export interface SyncGenerations {
  profile: number;
  householdSources: number;
}

export function getSyncGeneration(accountId: string, scopeId: string): number {
  const row = db
    .prepare("SELECT generation FROM sync_generations WHERE accountId = ? AND scopeId = ?")
    .get(accountId, scopeId) as { generation: number } | undefined;
  return row?.generation ?? 0;
}

export function getSyncGenerations(accountId: string, profileId: string): SyncGenerations {
  return {
    profile: getSyncGeneration(accountId, profileId),
    householdSources: getSyncGeneration(accountId, HOUSEHOLD_SOURCE_SCOPE_ID),
  };
}

/** Call inside the transaction that replaces the scope's rows. */
export function raiseSyncGeneration(accountId: string, scopeId: string): void {
  db.prepare(
    `
    INSERT INTO sync_generations (accountId, scopeId, generation, updatedAt)
    VALUES (?, ?, 1, ?)
    ON CONFLICT(accountId, scopeId) DO UPDATE SET
      generation = sync_generations.generation + 1,
      updatedAt = excluded.updatedAt
  `,
  ).run(accountId, scopeId, Date.now());
}

/**
 * The generation a pushed operation is checked against: a source change
 * belongs to the household list while the account shares one, and to the
 * profile otherwise; everything else belongs to the profile.
 */
export function generationScopeForOperation(
  accountId: string,
  entityType: string,
): keyof SyncGenerations {
  return entityType === "source" && isHouseholdMode(accountId) ? "householdSources" : "profile";
}

/**
 * Tells the web app the generations of the profile it asks for, on every
 * answer, and refuses a request it replays from its offline queue that was
 * made under an older generation (src/lib/replayHeaders.ts). A request
 * without the header is live, or was queued before the page knew a
 * generation, and is not checked, as a device's first sync is not.
 */
export function refuseReplayAfterRestore(req: Request, res: Response, next: NextFunction) {
  const profileId = req.get("x-profile-id");
  if (!profileId) return next();
  // There is one account (server/auth.ts).
  const accountId = "local";
  const generations = getSyncGenerations(accountId, profileId);
  res.setHeader(PROFILE_GENERATION_HEADER, String(generations.profile));
  res.setHeader(HOUSEHOLD_GENERATION_HEADER, String(generations.householdSources));

  const scope = /^\/api\/sources(\/|$)/.test(req.path)
    ? generationScopeForOperation(accountId, "source")
    : "profile";
  const sent = req.get(
    scope === "profile" ? PROFILE_GENERATION_HEADER : HOUSEHOLD_GENERATION_HEADER,
  );
  if (sent === undefined || Number(sent) === generations[scope]) return next();
  return res.status(409).json({
    error: "The data this change was made to was replaced on the server, so it wasn't saved.",
    generationChanged: true,
  });
}
