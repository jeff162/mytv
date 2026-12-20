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
// - Shows and recommendations: a second copy of a title is combined when it
//   arrives (titleCopies.ts). This catches copies stored before that, or
//   restored from a backup.
//
// Each change is logged like any other server edit, so devices pull it: the
// extra copies as deletes, the copy kept as an update when it changed. A
// database with nothing to combine is left untouched, so running at every
// start costs a query for each kind of row.

import { db, matchKey } from "../db";
import type { SourceRow } from "../db/types";
import { validateSourceLinks } from "../sourceRelations";
import { sourceSyncPayload } from "./profileSnapshot";
import { recordServerSyncOperation } from "./syncLog";
import { combineTitleCopies, type CombinedCopies } from "./titleCopies";

export function repairDuplicates(): CombinedCopies & { sources: number } {
  return db.transaction(() => ({
    sources: combineDuplicateSources(),
    ...combineTitleCopies(),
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
