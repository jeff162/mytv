/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// A profile holds a TMDB title once among its shows and once among its
// recommendations (the same media type and TMDB id, `isSameTmdbTitle`).
// Clients check for a title before adding it, but only against the copy of the
// profile they hold, so two of them can each add one, or match a title entered
// by hand to one. The server takes the second copy and combines the two at
// once:
// - Every path that adds a title or gives a row a TMDB id calls
//   `combineTitleCopies` after storing it.
// - A show keeps the row furthest along whole, its progress, status and
//   episode marks belonging together. What describes the title rather than
//   the watching is added from the others: notes of both, their recommenders,
//   and a rating, service or "suggest to others" the kept row lacks.
// - Each change is logged like any other server edit, so devices pull it.
// - The removed row's tombstone names the row kept (`mergedInto`). A client may
//   still hold edits of the removed one, made before it learned of this: they
//   go to the kept row (`keptCopyOf`, `editsForKeptCopy`) rather than being
//   lost or asked about as edits of a deleted show.
// - `combined_copies` keeps both rows as they were, to explain or put right a
//   combine by hand. Nothing in the app reads it.
// - Titles entered by hand with no TMDB id are left alone, since two titles
//   can share a name.

import { db } from "../db";
import type { RecommendationRow, ShowRow } from "../db/types";
import { RECOMMENDATION_SELECT, SHOW_SELECT, withoutTitleFields } from "../titles";
import type { MediaType } from "../../src/lib/titleIdentity";
import { listEpisodeMarks } from "./episodeMarks";
import { fieldEditTimes, recordFieldEdits } from "./fieldEdits";
import { showSyncPayload } from "./profileSnapshot";
import { recommendersOf, recordRecommender } from "./recommenders";
import { recordServerSyncOperation } from "./syncLog";
import { clearSyncTombstone } from "./syncTombstones";

export type TitleCopyKind = "show" | "recommendation";

export interface CombinedCopies {
  shows: number;
  recommendations: number;
}

const TABLES = { show: "shows", recommendation: "recommendations" } as const;
const NOTES_FIELDS = { show: "comments", recommendation: "notes" } as const;

/**
 * Combines the copies of each title the profile holds more than once, or
 * every profile's. Returns how many rows were removed.
 */
export function combineTitleCopies(profileId?: string): CombinedCopies {
  return db.transaction(() => ({
    shows: combineKind("show", profileId),
    recommendations: combineKind("recommendation", profileId),
  }))();
}

function combineKind(kind: TitleCopyKind, onlyProfileId?: string): number {
  const table = TABLES[kind];
  const titles = db
    .prepare(
      `SELECT profileId, mediaType, tmdbId FROM ${table}
       WHERE tmdbId IS NOT NULL ${onlyProfileId === undefined ? "" : "AND profileId = ?"}
       GROUP BY profileId, mediaType, tmdbId HAVING COUNT(*) > 1`,
    )
    .all(...(onlyProfileId === undefined ? [] : [onlyProfileId])) as Array<{
    profileId: string;
    mediaType: MediaType;
    tmdbId: number;
  }>;
  let removed = 0;
  for (const { profileId, mediaType, tmdbId } of titles) {
    const key = [profileId, mediaType, tmdbId];
    const where = `WHERE ${table}.profileId = ? AND ${table}.mediaType = ? AND ${table}.tmdbId = ?`;
    if (kind === "show") {
      const [kept, ...extra] = (db.prepare(`${SHOW_SELECT} ${where}`).all(key) as ShowRow[]).sort(
        furthestFirst,
      );
      combine(kind, kept, extra, ["rating", "service", "suggestToOthers"]);
      removed += extra.length;
    } else {
      const [kept, ...extra] = (
        db.prepare(`${RECOMMENDATION_SELECT} ${where}`).all(key) as RecommendationRow[]
      ).sort((a, b) => a.createdAt - b.createdAt || a.id.localeCompare(b.id));
      combine(kind, kept, extra, ["service"]);
      removed += extra.length;
    }
  }
  return removed;
}

/** Moves what [extra] add to [kept] and removes them. */
function combine<Row extends ShowRow | RecommendationRow>(
  kind: TitleCopyKind,
  kept: Row,
  extra: Row[],
  filledFields: Array<keyof Row & string>,
): void {
  const { profileId } = kept;
  const now = Date.now();
  const notesField = NOTES_FIELDS[kind] as keyof Row & string;
  const changes: Record<string, unknown> = {};
  // A value keeps the time it was edited, so a later edit of it that a device
  // has yet to send still wins.
  const take = (field: string, value: unknown, editedAt: number) => {
    changes[field] = value;
    recordFieldEdits(profileId, kind, kept.id, [field], editedAt);
  };

  recordCombined(kind, kept, extra, now);

  let notes = kept[notesField] as string | null;
  for (const copy of extra) {
    const times = fieldEditTimes(profileId, kind, copy.id);
    const editedAt = (field: string) => times.get(field) ?? copy.createdAt;
    // Unrated is stored as 0 or null.
    for (const field of filledFields) {
      if (!(changes[field] ?? kept[field]) && copy[field]) {
        take(field, copy[field], editedAt(field));
      }
    }
    const joined = joinNotes(notes, copy[notesField] as string | null);
    if (joined !== notes) {
      // Notes of both are newer than either, or an edit of one waiting to be
      // sent would replace the other's.
      take(notesField, joined, notes?.trim() ? now : editedAt(notesField));
      notes = joined;
    }
  }
  if (Object.keys(changes).length > 0) writeKept(kind, profileId, kept.id, changes, now);

  for (const copy of extra) {
    for (const { contactId, name, createdAt } of recommendersOf(profileId, kind, copy.id)) {
      recordRecommender({
        profileId,
        parentKind: kind,
        parentId: kept.id,
        contactId,
        name,
        createdAt,
      });
    }
    db.prepare(`DELETE FROM ${TABLES[kind]} WHERE id = ? AND profileId = ?`).run(
      copy.id,
      profileId,
    );
    // Rows combined into this one before now belong to the kept one.
    db.prepare(
      "UPDATE sync_tombstones SET mergedInto = ? WHERE profileId = ? AND entityType = ? AND mergedInto = ?",
    ).run(kept.id, profileId, kind, copy.id);
    // An older tombstone dated ahead (the clock can step back) would stand.
    clearSyncTombstone({ profileId, entityType: kind, entityId: copy.id });
    recordServerSyncOperation({
      profileId,
      entityType: kind,
      entityId: copy.id,
      action: "delete",
      payload: { id: copy.id, profileId, updatedAt: now },
      createdAt: now,
      mergedInto: kept.id,
    });
  }
}

// Called before anything changes. Of more than two copies, each removed one
// is recorded with the kept row as it was before any was added to it.
function recordCombined(
  kind: TitleCopyKind,
  kept: ShowRow | RecommendationRow,
  extra: Array<ShowRow | RecommendationRow>,
  now: number,
): void {
  const { profileId } = kept;
  const marks = kind === "show" ? listEpisodeMarks(profileId) : [];
  const asStored = (row: ShowRow | RecommendationRow) =>
    JSON.stringify({
      ...withoutTitleFields(row),
      episodeMarks: marks.filter((mark) => mark.showId === row.id),
      recommenders: recommendersOf(profileId, kind, row.id),
    });
  const insert = db.prepare(
    `INSERT INTO combined_copies
       (profileId, entityType, removedId, keptId, combinedAt, removedCopy, keptCopy)
     VALUES (?, ?, ?, ?, ?, ?, ?)`,
  );
  const keptCopy = asStored(kept);
  for (const copy of extra) {
    insert.run(profileId, kind, copy.id, kept.id, now, asStored(copy), keptCopy);
  }
}

/** Both notes, one after the other, or one when it already holds the other. */
function joinNotes(kept: string | null, added: string | null): string | null {
  const ours = kept?.trim() ?? "";
  const theirs = added?.trim() ?? "";
  if (!theirs || ours.includes(theirs)) return kept;
  return theirs.includes(ours) ? theirs : `${ours}\n\n${theirs}`;
}

function writeKept(
  kind: TitleCopyKind,
  profileId: string,
  id: string,
  changes: Record<string, unknown>,
  now: number,
): void {
  const set = Object.keys(changes).map((field) => `${field} = @${field}`);
  db.prepare(
    `UPDATE ${TABLES[kind]} SET ${set.join(", ")}, updatedAt = MAX(updatedAt, @now)
     WHERE id = @id AND profileId = @profileId`,
  ).run({ ...changes, now, id, profileId });
  recordServerSyncOperation({
    profileId,
    entityType: kind,
    entityId: id,
    action: "update",
    payload: copyPayload(profileId, kind, id) ?? null,
    createdAt: now,
  });
}

/** A show or recommendation as a sync operation carries it. */
export function copyPayload(
  profileId: string,
  kind: TitleCopyKind,
  id: string,
): Record<string, unknown> | undefined {
  const select = kind === "show" ? SHOW_SELECT : RECOMMENDATION_SELECT;
  const row = db
    .prepare(`${select} WHERE ${TABLES[kind]}.id = ? AND ${TABLES[kind]}.profileId = ?`)
    .get(id, profileId) as ShowRow | RecommendationRow | undefined;
  if (!row) return undefined;
  return kind === "show" ? showSyncPayload(row as ShowRow) : withoutTitleFields(row);
}

// Furthest episode first; between copies at the same one, a watched one,
// then the one watched or changed last.
function furthestFirst(a: ShowRow, b: ShowRow): number {
  return (
    b.currentSeason - a.currentSeason ||
    b.currentEpisode - a.currentEpisode ||
    b.isArchived - a.isArchived ||
    (b.lastWatchedAt ?? 0) - (a.lastWatchedAt ?? 0) ||
    b.updatedAt - a.updatedAt ||
    a.id.localeCompare(b.id)
  );
}

const MERGED = (kind: TitleCopyKind) => `
  FROM sync_tombstones
  WHERE profileId = ? AND entityType = '${kind}'
    AND mergedInto IN (SELECT id FROM ${TABLES[kind]} WHERE profileId = sync_tombstones.profileId)
    AND entityId NOT IN (SELECT id FROM ${TABLES[kind]})`;

/** The row the copy [id] was combined into, or null when it was not. */
export function keptCopyOf(
  profileId: string | undefined,
  kind: TitleCopyKind,
  id: string,
): string | null {
  if (!profileId) return null;
  const row = db
    .prepare(`SELECT mergedInto ${MERGED(kind)} AND entityId = ?`)
    .get(profileId, id) as { mergedInto: string } | undefined;
  return row?.mergedInto ?? null;
}

/**
 * The ids of rows combined into others, for a device's snapshot: it drops its
 * own rows with these ids, and sends changes to them without asking its user,
 * because the server knows where they go.
 */
export function listMergedCopies(profileId: string): {
  shows: string[];
  recommendations: string[];
} {
  const ids = (kind: TitleCopyKind) =>
    db
      .prepare(`SELECT entityId ${MERGED(kind)} ORDER BY entityId`)
      .pluck()
      .all(profileId) as string[];
  return { shows: ids("show"), recommendations: ids("recommendation") };
}

// Fields of an update that say which row it is, not what was edited.
const ENVELOPE_FIELDS = new Set(["id", "profileId", "updatedAt", "baseVersions"]);

/** The fields an update means to change. */
export function editedFieldsOf(update: Record<string, unknown>): string[] {
  return Object.keys(update).filter((field) => !ENVELOPE_FIELDS.has(field));
}

/**
 * An update of a removed copy, made into one of the row [keptId]. Returns
 * null for `edits` when nothing is left to apply.
 * - Notes are added to the kept row's here, rather than replacing them, and
 *   `notesKept` says so.
 * - A position counts only if it is farther: its version was the other row's,
 *   so it is given one that matches nothing. Watch Later has no such rule and
 *   goes by its time.
 * - The title and TMDB id stay as they are. Undoing Find on TMDB on the removed
 *   copy must not take the title off the kept row.
 */
export function editsForKeptCopy(
  profileId: string,
  kind: TitleCopyKind,
  keptId: string,
  update: Record<string, unknown>,
): { edits: Record<string, unknown> | null; notesKept: boolean } {
  const notesField = NOTES_FIELDS[kind];
  const {
    title: _title,
    tmdbId: _tmdbId,
    mediaType: _mediaType,
    baseVersions: _baseVersions,
    [notesField]: added,
    ...rest
  } = update;
  let notesKept = false;
  if (typeof added === "string" && added.trim()) {
    const notes = copyPayload(profileId, kind, keptId)?.[notesField] as string | null;
    const joined = joinNotes(notes, added);
    if (joined !== notes) {
      const now = Date.now();
      db.transaction(() => {
        recordFieldEdits(profileId, kind, keptId, [notesField], now);
        writeKept(kind, profileId, keptId, { [notesField]: joined }, now);
      })();
    }
    notesKept = true;
  }
  if (editedFieldsOf(rest).length === 0) return { edits: null, notesKept };
  const movesPosition = rest.currentSeason !== undefined || rest.currentEpisode !== undefined;
  return {
    edits: {
      ...rest,
      ...(rest.id === undefined ? {} : { id: keptId }),
      ...(movesPosition ? { baseVersions: { progress: 0 } } : {}),
    },
    notesKept,
  };
}
