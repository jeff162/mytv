/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Combines rows that are one thing stored twice, run at startup.
//
// - Sources: a list holds one source per name, ignoring case and
//   surrounding spaces (architecture.md → source invariants). Every write
//   path refuses a second one now, but lists written before that, and the
//   household lists copied from them, can hold two.
// - Shows: a profile holds a TMDB title once (the same media type and TMDB
//   id, `isSameTmdbTitle`). Add Title and Accept check for it, but two
//   devices adding a title while offline each send a copy, and nothing on
//   the server stops that yet. Titles entered by hand with no TMDB id are
//   left alone, since two titles can share a name.
//
// Each change is logged like any other server edit, so devices pull it: the
// extra copies as deletes, the copy kept as an update when it changed. A
// database with nothing to combine is left untouched, so running at every
// start costs two queries.

import { db, matchKey } from "../db";
import type { ShowRow, SourceRow, StoredShowRow } from "../db/types";
import { validateSourceLinks } from "../sourceRelations";
import { SHOW_SELECT } from "../titles";
import { recordFieldEdits } from "./fieldEdits";
import { showSyncPayload, sourceSyncPayload } from "./profileSnapshot";
import { recommendersOf, recordRecommender } from "./recommenders";
import { recordServerSyncOperation } from "./syncLog";

export function repairDuplicates(): { sources: number; shows: number } {
  return db.transaction(() => ({
    sources: combineDuplicateSources(),
    shows: combineDuplicateShows(),
  }))();
}

// The copy kept is the one changed last, the latest word on that name;
// links to the others follow it. Returns how many copies were removed.
function combineDuplicateSources(): number {
  const scopes = db
    .prepare(
      `SELECT DISTINCT profileId FROM sources
       GROUP BY profileId, match_key(name) HAVING COUNT(*) > 1`,
    )
    .all() as Array<{ profileId: string }>;
  let removed = 0;
  for (const { profileId: scopeId } of scopes) {
    const rows = sourceList(scopeId);
    const groups = new Map<string, SourceRow[]>();
    for (const row of rows) {
      const key = matchKey(row.name);
      groups.set(key, [...(groups.get(key) ?? []), row]);
    }
    const keptFor = new Map<string, string>();
    for (const group of groups.values()) {
      if (group.length < 2) continue;
      const [kept, ...extra] = [...group].sort(
        (a, b) => b.updatedAt - a.updatedAt || a.id.localeCompare(b.id),
      );
      for (const row of extra) keptFor.set(row.id, kept.id);
    }
    const now = Date.now();
    for (const [id] of keptFor) {
      db.prepare("DELETE FROM sources WHERE id = ? AND profileId = ?").run(id, scopeId);
      recordServerSyncOperation({
        profileId: scopeId,
        entityType: "source",
        entityId: id,
        action: "delete",
        payload: { id, profileId: scopeId, updatedAt: now },
        createdAt: now,
      });
      removed += 1;
    }
    relinkSources(scopeId, keptFor, now);
  }
  return removed;
}

// Points each link to a removed copy at the copy kept. A link that would
// then name its own source, or close a loop, is dropped instead.
function relinkSources(scopeId: string, keptFor: Map<string, string>, now: number): void {
  for (const row of sourceList(scopeId)) {
    const alias = row.aliasForSourceId && keptFor.get(row.aliasForSourceId);
    const provider = row.providedBySourceId && keptFor.get(row.providedBySourceId);
    if (!alias && !provider) continue;
    let links = {
      aliasForSourceId: alias || row.aliasForSourceId,
      providedBySourceId: provider || row.providedBySourceId,
    };
    if (linksBreakRules(scopeId, row, links)) {
      links = {
        aliasForSourceId: alias ? null : row.aliasForSourceId,
        providedBySourceId: provider ? null : row.providedBySourceId,
      };
    }
    db.prepare(
      `UPDATE sources SET aliasForSourceId = ?, providedBySourceId = ?,
         relationshipVersion = relationshipVersion + 1, updatedAt = ?
       WHERE id = ? AND profileId = ?`,
    ).run(links.aliasForSourceId, links.providedBySourceId, now, row.id, scopeId);
    const updated = db.prepare("SELECT * FROM sources WHERE id = ?").get(row.id) as SourceRow;
    recordServerSyncOperation({
      profileId: scopeId,
      entityType: "source",
      entityId: row.id,
      action: "update",
      payload: sourceSyncPayload(updated),
      createdAt: now,
    });
  }
}

// The copy kept is the one furthest along, its progress, status and episode
// marks belonging together. From the others it takes only what describes
// the title rather than the watching: a rating, notes or "suggest to
// others" it lacks, and their recommenders. Returns how many copies were
// removed.
function combineDuplicateShows(): number {
  const titles = db
    .prepare(
      `SELECT profileId, mediaType, tmdbId FROM shows WHERE tmdbId IS NOT NULL
       GROUP BY profileId, mediaType, tmdbId HAVING COUNT(*) > 1`,
    )
    .all() as Array<Pick<ShowRow, "profileId" | "mediaType" | "tmdbId">>;
  let removed = 0;
  for (const { profileId, mediaType, tmdbId } of titles) {
    const copies = db
      .prepare(
        `${SHOW_SELECT} WHERE shows.profileId = ? AND shows.mediaType = ? AND shows.tmdbId = ?`,
      )
      .all(profileId, mediaType, tmdbId) as ShowRow[];
    const [kept, ...extra] = copies.sort(furthestFirst);
    const filled: Partial<StoredShowRow> = {};
    for (const copy of extra) {
      if (kept.rating == null && filled.rating == null && copy.rating != null) {
        filled.rating = copy.rating;
      }
      if (!kept.comments?.trim() && !filled.comments && copy.comments?.trim()) {
        filled.comments = copy.comments;
      }
      if (!kept.suggestToOthers && copy.suggestToOthers) filled.suggestToOthers = 1;
    }
    const now = Date.now();
    // Read before the deletes, which take them with their show.
    const recommenders = extra.flatMap((copy) => recommendersOf(profileId, "show", copy.id));
    for (const copy of extra) {
      db.prepare("DELETE FROM shows WHERE id = ? AND profileId = ?").run(copy.id, profileId);
      recordServerSyncOperation({
        profileId,
        entityType: "show",
        entityId: copy.id,
        action: "delete",
        payload: { id: copy.id, profileId, updatedAt: now },
        createdAt: now,
      });
      removed += 1;
    }
    const fields = Object.keys(filled);
    if (fields.length > 0) {
      const set = fields.map((field) => `${field} = @${field}`).join(", ");
      db.prepare(
        `UPDATE shows SET ${set}, updatedAt = @now WHERE id = @id AND profileId = @profileId`,
      ).run({ ...filled, now, id: kept.id, profileId });
      recordFieldEdits(profileId, "show", kept.id, fields, now);
      const row = db.prepare(`${SHOW_SELECT} WHERE shows.id = ?`).get(kept.id) as ShowRow;
      recordServerSyncOperation({
        profileId,
        entityType: "show",
        entityId: kept.id,
        action: "update",
        payload: showSyncPayload(row),
        createdAt: now,
      });
    }
    for (const { contactId, name } of recommenders) {
      recordRecommender({ profileId, parentKind: "show", parentId: kept.id, contactId, name });
    }
  }
  return removed;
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

function linksBreakRules(
  scopeId: string,
  row: SourceRow,
  links: Pick<SourceRow, "aliasForSourceId" | "providedBySourceId">,
): boolean {
  const rows = sourceList(scopeId).map((other) =>
    other.id === row.id ? { ...other, ...links } : other,
  );
  return validateSourceLinks(row.id, rows, {}) !== null;
}

function sourceList(scopeId: string): SourceRow[] {
  return db.prepare("SELECT * FROM sources WHERE profileId = ?").all(scopeId) as SourceRow[];
}
