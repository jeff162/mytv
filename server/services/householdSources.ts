/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Joining and leaving the household source list (ADR-007).
//
// Each profile uses its own source list or the household list
// (`profiles.useHouseholdSources`, read by server/sourceScope.ts). Its own
// list is kept while it shares, unedited, so leaving can bring it back.
// The household list exists only while some profile uses it:
//
//   - Joining when no other profile uses it starts it as a copy of the
//     joining profile's list. Joining when others do merges the profile's
//     list into it: a source with the same name (ignoring case, as the name
//     check does) keeps the household's version, and the others are added.
//   - Leaving either restores the profile's own list as it was, or first
//     replaces it with a copy of the household list. The last profile to
//     leave deletes the household list, since the next to join starts it
//     again from its own list.
//
// Starting or deleting the household list changes it without sync
// operations, so it raises its generation (server/services/syncGenerations.ts).
// The merge on joining is logged under the household list, so devices
// syncing it pull the additions. The copy on leaving goes to the
// profile's own list as ordinary source changes, so the profile's other
// devices pull it.
//
// The web app's request and a device's queued profile change both apply
// a change here, newest edit winning as for the profile's other fields
// (server/services/fieldEdits.ts). A device that already merged or copied
// on its own, offline, sends those rows as ordinary changes and says so
// (`householdListsSent`), so the merge or copy is not made twice. Starting
// and deleting the household list happen here whatever the device did:
// they follow from who uses it when the change arrives.

import crypto from "crypto";
import { db, matchKey } from "../db";
import type { SourceRow } from "../db/types";
import { HOUSEHOLD_SOURCE_SCOPE_ID, usesHouseholdSources } from "../sourceScope";
import { insertSource } from "../rowInserts";
import { fieldEditTimes, recordFieldEdits } from "./fieldEdits";
import { sourceSyncPayload } from "./profileSnapshot";
import { raiseSyncGeneration } from "./syncGenerations";
import { recordServerSyncOperation } from "./syncLog";

/** What leaving does with the profile's own list. */
export type HouseholdLeave = "restore" | "copy";

export interface HouseholdSourcesChange {
  useHouseholdSources: boolean;
  /** Required to leave. */
  householdLeave?: HouseholdLeave;
  /** The device made the merge or copy itself and sends the rows. */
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
    join(profileId, change.householdListsSent, editedAt);
  } else if (!change.useHouseholdSources && using) {
    if (!change.householdLeave) {
      return {
        ok: false,
        error: "Leaving household sources needs a choice: restore your old sources or copy.",
      };
    }
    leave(profileId, change.householdLeave, change.householdListsSent);
  }
  recordFieldEdits(profileId, "profile", profileId, [FIELD], editedAt);
  return { ok: true, stale: false };
}

/** Whether a new profile starts using the household list. */
export function householdSourcesInUse(exceptProfileId = ""): boolean {
  return Boolean(
    db
      .prepare("SELECT 1 FROM profiles WHERE useHouseholdSources = 1 AND id != ? LIMIT 1")
      .get(exceptProfileId),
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
 * the merge on join matches them: how many sources only the profile's list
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

function join(profileId: string, listsSent: boolean, joinedAt: number): void {
  if (!householdSourcesInUse(profileId)) {
    const own = sourceList(profileId);
    db.prepare("DELETE FROM sources WHERE profileId = ?").run(HOUSEHOLD_SOURCE_SCOPE_ID);
    insertCopies(HOUSEHOLD_SOURCE_SCOPE_ID, own, new Map());
    raiseSyncGeneration(HOUSEHOLD_SOURCE_SCOPE_ID);
  } else if (!listsSent) {
    mergeIntoHousehold(profileId);
  }
  db.prepare("UPDATE profiles SET useHouseholdSources = 1, householdJoinedAt = ? WHERE id = ?").run(
    joinedAt,
    profileId,
  );
}

function leave(profileId: string, choice: HouseholdLeave, listsSent: boolean): void {
  if (choice === "copy" && !listsSent) copyHouseholdToOwn(profileId);
  db.prepare(
    "UPDATE profiles SET useHouseholdSources = 0, householdJoinedAt = NULL WHERE id = ?",
  ).run(profileId);
  dropHouseholdSourcesIfUnused();
}

// Each of the profile's sources whose name the household list lacks is
// added. Links follow a source to the household's version of it. The
// added rows link only to each other and to rows already there, which
// link only among themselves, so no loop can form that the profile's own
// list did not already have.
function mergeIntoHousehold(profileId: string): void {
  const sameName = db.prepare(
    "SELECT id FROM sources WHERE profileId = ? AND match_key(name) = match_key(?)",
  );
  const linkTo = new Map<string, string>();
  const added: SourceRow[] = [];
  for (const row of sourceList(profileId)) {
    const existing = sameName.get(HOUSEHOLD_SOURCE_SCOPE_ID, row.name) as
      Pick<SourceRow, "id"> | undefined;
    if (existing) {
      linkTo.set(row.id, existing.id);
    } else {
      added.push(row);
    }
  }
  for (const row of insertCopies(HOUSEHOLD_SOURCE_SCOPE_ID, added, linkTo)) {
    recordServerSyncOperation({
      profileId: HOUSEHOLD_SOURCE_SCOPE_ID,
      entityType: "source",
      entityId: row.id,
      action: "create",
      payload: sourceSyncPayload(row),
      createdAt: row.updatedAt,
    });
  }
}

function copyHouseholdToOwn(profileId: string): void {
  const now = Date.now();
  for (const { id } of sourceList(profileId)) {
    recordServerSyncOperation({
      profileId,
      entityType: "source",
      entityId: id,
      action: "delete",
      payload: { id, profileId, updatedAt: now },
      createdAt: now,
    });
  }
  db.prepare("DELETE FROM sources WHERE profileId = ?").run(profileId);
  const copies = insertCopies(profileId, sourceList(HOUSEHOLD_SOURCE_SCOPE_ID), new Map());
  for (const row of copies) {
    recordServerSyncOperation({
      profileId,
      entityType: "source",
      entityId: row.id,
      action: "create",
      payload: sourceSyncPayload(row),
      createdAt: row.updatedAt,
    });
  }
}

// Copies [rows] into [scopeId] under new ids, since a source's id is
// unique across lists. A link to a copied row follows it to its copy, one
// in [linkTo] goes where it says, and any other is dropped. A row named as
// an earlier one is not copied, and links to it follow the earlier one's
// copy, so the list keeps one source per name. Returns the copies.
function insertCopies(
  scopeId: string,
  rows: SourceRow[],
  linkTo: Map<string, string>,
): SourceRow[] {
  const ids = new Map(linkTo);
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
  const select = db.prepare("SELECT * FROM sources WHERE id = ?");
  return copied.map((row) => select.get(ids.get(row.id)) as SourceRow);
}

function sourceList(scopeId: string): SourceRow[] {
  return db.prepare("SELECT * FROM sources WHERE profileId = ?").all(scopeId) as SourceRow[];
}
