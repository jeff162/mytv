/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Joining and leaving the household source list (ADR-007).
//
// Each profile uses its own source list or the household list
// (`profiles.useHouseholdSources`, read by server/sourceScope.ts). Its own
// list is kept while it shares, unedited, so leaving can bring it back.
// The household list exists only while some profile uses it, a private
// profile kept on a device included (server/services/privateProfiles.ts):
//
//   - Joining when no other profile uses it starts it as a copy of the
//     joining profile's list. Joining when others do only switches the
//     profile to it: the profile's own sources are not added, since the
//     household list says what the household has, and a missing one can be
//     added to it.
//   - Leaving either restores the profile's own list as it was, or first
//     adds the household's sources to it: a source with the same name
//     (ignoring case, as the name check does) takes the household's
//     version, since the profile's own list went unedited while it shared,
//     and the others are added. The last profile to leave deletes the
//     household list, since the next to join starts it again from its own
//     list.
//
// A private profile's own list is on its device alone, so it only joins a
// list in use, and its device does the merge on leaving.
//
// Starting or deleting the household list changes it without sync
// operations, so it raises its generation (server/services/syncGenerations.ts).
// The merge on leaving goes to the profile's own list as ordinary source
// changes, so the profile's other devices pull it.
//
// The web app's request and a device's queued profile change both apply
// a change here, newest edit winning as for the profile's other fields
// (server/services/fieldEdits.ts). A device that already merged on its
// own, offline, sends those rows as ordinary changes and says so
// (`householdListsSent`), so the merge is not made twice. Starting and
// deleting the household list happen here whatever the device did: they
// follow from who uses it when the change arrives.

import crypto from "crypto";
import { db, matchKey } from "../db";
import type { SourceRow } from "../db/types";
import { HOUSEHOLD_SOURCE_SCOPE_ID, usesHouseholdSources } from "../sourceScope";
import { insertSource } from "../rowInserts";
import { normalizeSourceLinks } from "../sourceRelations";
import { buildUpdateClause, SOURCE_UPDATABLE_COLUMNS } from "../updateClause";
import { SOURCE_VERSION_GROUPS } from "../../src/lib/sourceVersions";
import { fieldEditTimes, recordFieldEdits } from "./fieldEdits";
import { sourceSyncPayload } from "./profileSnapshot";
import { raiseSyncGeneration } from "./syncGenerations";
import { recordServerSyncOperation } from "./syncLog";

/**
 * What leaving does with the profile's own list: `copy` adds the
 * household's sources to it.
 */
export type HouseholdLeave = "restore" | "copy";

export interface HouseholdSourcesChange {
  useHouseholdSources: boolean;
  /** Required to leave. */
  householdLeave?: HouseholdLeave;
  /** The device made the merge on leaving itself and sends the rows. */
  householdListsSent: boolean;
}

const FIELD = "useHouseholdSources";

/**
 * Reads a change from a request body or a profile operation's payload:
 * null when it has none, an error when it has one that is malformed.
 */
export function readHouseholdSourcesChange(
  body: Record<string, unknown>,
): HouseholdSourcesChange | null | { error: string } {
  if (!Object.hasOwn(body, FIELD)) return null;
  if (typeof body.useHouseholdSources !== "boolean") {
    return { error: "useHouseholdSources must be true or false." };
  }
  const leave = body.householdLeave;
  if (leave !== undefined && leave !== "restore" && leave !== "copy") {
    return { error: 'householdLeave must be "restore" or "copy".' };
  }
  return {
    useHouseholdSources: body.useHouseholdSources,
    householdLeave: leave,
    householdListsSent: body.householdListsSent === true,
  };
}

/**
 * Joins or leaves at [editedAt]. Call inside a transaction. A change older
 * than the last one made to the setting is dropped (`stale`), and one that
 * matches the current setting changes nothing but its time.
 */
export function applyHouseholdSourcesChange(
  profileId: string,
  change: HouseholdSourcesChange,
  editedAt: number,
): { ok: true; stale: boolean } | { ok: false; error: string } {
  if (editedAt < (fieldEditTimes(profileId, "profile", profileId).get(FIELD) ?? 0)) {
    return { ok: true, stale: true };
  }
  const using = usesHouseholdSources(profileId);
  if (change.useHouseholdSources && !using) {
    join(profileId, editedAt);
  } else if (!change.useHouseholdSources && using) {
    if (!change.householdLeave) {
      return {
        ok: false,
        error:
          "Leaving household sources needs a choice: restore your old sources or add the household's.",
      };
    }
    leave(profileId, change.householdLeave, change.householdListsSent);
  }
  recordFieldEdits(profileId, "profile", profileId, [FIELD], editedAt);
  return { ok: true, stale: false };
}

/**
 * Whether any profile uses the household list, on the server or private,
 * leaving out one: a server profile by its id, or with [exceptDeviceId] the
 * copy of a private profile on that device. A new profile starts on the
 * list when one does.
 */
export function householdSourcesInUse(exceptProfileId = "", exceptDeviceId = ""): boolean {
  return Boolean(
    db
      .prepare(
        `
        SELECT 1 FROM profiles WHERE useHouseholdSources = 1 AND id != ?
        UNION ALL
        SELECT 1 FROM private_household_users
        WHERE NOT (privateProfileId = ? AND deviceId = ?)
        LIMIT 1
      `,
      )
      .get(exceptProfileId, exceptProfileId, exceptDeviceId),
  );
}

/**
 * Whether a device syncing as this profile may sync the household list: a
 * server profile that uses it, or a private one whose copy on that device
 * does. The web app's routes act on server profiles alone, so they ask
 * `usesHouseholdSources`.
 */
export function syncsHouseholdSources(profileId: string, deviceId: string | null): boolean {
  return (
    usesHouseholdSources(profileId) ||
    Boolean(
      db
        .prepare(
          "SELECT 1 FROM private_household_users WHERE privateProfileId = ? AND deviceId = ?",
        )
        .get(profileId, deviceId ?? ""),
    )
  );
}

/**
 * Deletes the household list once no profile uses it, as after the last
 * user is deleted. Call inside a transaction.
 */
export function dropHouseholdSourcesIfUnused(): void {
  if (householdSourcesInUse()) return;
  const removed = db
    .prepare("DELETE FROM sources WHERE profileId = ?")
    .run(HOUSEHOLD_SOURCE_SCOPE_ID);
  if (removed.changes > 0) raiseSyncGeneration(HOUSEHOLD_SOURCE_SCOPE_ID);
}

/**
 * How the profile's own list compares with the household list, by name as
 * the merge on leaving matches them: how many sources only the profile's list
 * has, and how many only the household's has. For the leave dialog.
 */
export function compareWithHousehold(profileId: string): {
  ownOnlyCount: number;
  householdOnlyCount: number;
} {
  const onlyIn = db.prepare(`
    SELECT COUNT(*) AS count FROM sources AS s
    WHERE s.profileId = ?
      AND NOT EXISTS (
        SELECT 1 FROM sources AS o
        WHERE o.profileId = ? AND match_key(o.name) = match_key(s.name)
      )
  `);
  const count = (from: string, other: string) =>
    (onlyIn.get(from, other) as { count: number }).count;
  return {
    ownOnlyCount: count(profileId, HOUSEHOLD_SOURCE_SCOPE_ID),
    householdOnlyCount: count(HOUSEHOLD_SOURCE_SCOPE_ID, profileId),
  };
}

/** The number of sources in the profile's own list, for the dialogs. */
export function ownSourceCount(profileId: string): number {
  return (
    db.prepare("SELECT COUNT(*) AS count FROM sources WHERE profileId = ?").get(profileId) as {
      count: number;
    }
  ).count;
}

function join(profileId: string, joinedAt: number): void {
  if (!householdSourcesInUse(profileId)) {
    const own = sourceList(profileId);
    db.prepare("DELETE FROM sources WHERE profileId = ?").run(HOUSEHOLD_SOURCE_SCOPE_ID);
    insertCopies(HOUSEHOLD_SOURCE_SCOPE_ID, own);
    raiseSyncGeneration(HOUSEHOLD_SOURCE_SCOPE_ID);
  }
  db.prepare("UPDATE profiles SET useHouseholdSources = 1, householdJoinedAt = ? WHERE id = ?").run(
    joinedAt,
    profileId,
  );
}

function leave(profileId: string, choice: HouseholdLeave, listsSent: boolean): void {
  if (choice === "copy" && !listsSent) mergeHouseholdIntoOwn(profileId);
  db.prepare(
    "UPDATE profiles SET useHouseholdSources = 0, householdJoinedAt = NULL WHERE id = ?",
  ).run(profileId);
  dropHouseholdSourcesIfUnused();
}

// Each household source goes into the profile's own list: over the
// source of the same name there, which takes the household's version, or
// as a copy under a new id. Links follow a source to its place in the own
// list. The household's links reach only household sources, which the
// own list then has in the household's shape, so no loop can form that
// the household list did not already have. The changes are logged with a
// source after the ones it links to, so a device replaying them never
// sees a link to a source it does not have yet.
function mergeHouseholdIntoOwn(profileId: string): void {
  const own = new Map(sourceList(profileId).map((row) => [matchKey(row.name), row]));
  const household = linkedFirst(sourceList(HOUSEHOLD_SOURCE_SCOPE_ID));
  // A second household source of one name follows the first, as a copy
  // does, so the list keeps one source per name.
  const ids = new Map<string, string>();
  const idByName = new Map<string, string>();
  for (const row of household) {
    const key = matchKey(row.name);
    const id = idByName.get(key) ?? own.get(key)?.id ?? crypto.randomUUID();
    idByName.set(key, id);
    ids.set(row.id, id);
  }
  const link = (id: string | null) => (id ? (ids.get(id) ?? null) : null);
  const written = new Set<string>();
  const now = Date.now();
  for (const row of household) {
    const id = ids.get(row.id)!;
    if (written.has(id)) continue;
    written.add(id);
    const notSelf = (target: string | null) => (target === id ? null : target);
    const fields = {
      name: row.name,
      type: row.type,
      networkName: row.networkName,
      isActive: row.isActive,
      suspendedAt: row.suspendedAt,
      ...normalizeSourceLinks({
        aliasForSourceId: notSelf(link(row.aliasForSourceId)),
        providedBySourceId: notSelf(link(row.providedBySourceId)),
      }),
    };
    const existing = own.get(matchKey(row.name));
    if (!existing) {
      insertSource({ id, profileId, ...fields, updatedAt: now });
      logSourceChange(profileId, id, "create");
      continue;
    }
    // Each group that changes goes whole, with its version raised, as an
    // edit of the source would.
    const updates: Record<string, unknown> = {};
    for (const group of Object.values(SOURCE_VERSION_GROUPS)) {
      const changed = group.fields.some((field) => fields[field] !== existing[field]);
      if (!changed) continue;
      for (const field of group.fields) updates[field] = fields[field];
      updates[group.column] = existing[group.column] + 1;
    }
    const built = buildUpdateClause(SOURCE_UPDATABLE_COLUMNS, updates);
    if (!built) continue;
    db.prepare(
      `UPDATE sources SET ${built.setClause}, updatedAt = ? WHERE id = ? AND profileId = ?`,
    ).run(...built.values, now, id, profileId);
    logSourceChange(profileId, id, "update");
  }
}

function logSourceChange(profileId: string, id: string, action: "create" | "update"): void {
  const row = db.prepare("SELECT * FROM sources WHERE id = ?").get(id) as SourceRow;
  recordServerSyncOperation({
    profileId,
    entityType: "source",
    entityId: id,
    action,
    payload: sourceSyncPayload(row),
    createdAt: row.updatedAt,
  });
}

// [rows] with each after the rows of the list it links to. A loop of links,
// which the link checks refuse, goes as it is.
function linkedFirst(rows: SourceRow[]): SourceRow[] {
  const inList = new Set(rows.map((row) => row.id));
  const placed = new Set<string>();
  const waiting = [...rows];
  const ordered: SourceRow[] = [];
  const ready = (row: SourceRow) =>
    [row.aliasForSourceId, row.providedBySourceId].every(
      (id) => id == null || !inList.has(id) || placed.has(id),
    );
  while (waiting.length > 0) {
    const index = Math.max(0, waiting.findIndex(ready));
    const [next] = waiting.splice(index, 1);
    placed.add(next.id);
    ordered.push(next);
  }
  return ordered;
}

// Copies [rows] into [scopeId] under new ids, since a source's id is
// unique across lists. A link to a copied row follows it to its copy, and
// any other is dropped. A row named as an earlier one is not copied, and
// links to it follow the earlier one's copy, so the list keeps one source
// per name.
function insertCopies(scopeId: string, rows: SourceRow[]): void {
  const ids = new Map<string, string>();
  const copyByName = new Map<string, string>();
  const copied: SourceRow[] = [];
  for (const row of rows) {
    const earlier = copyByName.get(matchKey(row.name));
    if (earlier) {
      ids.set(row.id, earlier);
      continue;
    }
    const id = crypto.randomUUID();
    ids.set(row.id, id);
    copyByName.set(matchKey(row.name), id);
    copied.push(row);
  }
  const link = (id: string | null) => (id ? (ids.get(id) ?? null) : null);
  const now = Date.now();
  for (const row of copied) {
    const id = ids.get(row.id)!;
    const notSelf = (target: string | null) => (target === id ? null : target);
    insertSource({
      id,
      profileId: scopeId,
      name: row.name,
      type: row.type,
      isActive: row.isActive,
      networkName: row.networkName,
      aliasForSourceId: notSelf(link(row.aliasForSourceId)),
      providedBySourceId: notSelf(link(row.providedBySourceId)),
      suspendedAt: row.suspendedAt,
      updatedAt: now,
    });
  }
}

function sourceList(scopeId: string): SourceRow[] {
  return db.prepare("SELECT * FROM sources WHERE profileId = ?").all(scopeId) as SourceRow[];
}
