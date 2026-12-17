/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Safe dynamic UPDATE construction.
//
// PATCH endpoints and synced updates take partial updates whose keys
// name columns. Column names cannot be bound as parameters, so each key
// is checked against a per-table allow-list before it reaches the SET
// clause; otherwise a client could add SET targets of its own. Unknown
// keys are dropped (and warned about in the log) rather than rejected,
// so that stale fields from older clients in the offline replay queue
// do not fail.
//
// A dropped key fails silently, so a new column a client may edit must
// be added here. `tests/updatableColumns.test.ts` fails until each new
// column is either in its allow-list or listed there as not editable.

export const SHOW_UPDATABLE_COLUMNS = new Set<string>([
  "title",
  "service",
  "tmdbId",
  "currentSeason",
  "currentEpisode",
  "progressVersion",
  "status",
  "posterUrl",
  "nextEpisodeReleaseDate",
  "lastAiredDate",
  "totalSeasons",
  "totalEpisodes",
  "tmdbData",
  "isArchived",
  "lastAcknowledgedEpisode",
  "rating",
  "suggestToOthers",
  "comments",
  "lastWatchedAt",
  "watchingSpecials",
]);

export const SOURCE_UPDATABLE_COLUMNS = new Set<string>([
  "name",
  "type",
  "isActive",
  "networkName",
  "aliasForSourceId",
  "providedBySourceId",
  "suspendedAt",
  "detailsVersion",
  "availabilityVersion",
  "relationshipVersion",
]);

export const RECOMMENDATION_UPDATABLE_COLUMNS = new Set<string>([
  "title",
  "notes",
  "service",
  "tmdbId",
  "posterUrl",
]);

export const CONTACT_UPDATABLE_COLUMNS = new Set<string>(["name", "friendProfileId"]);

// A profile's own fields a device may sync (server/services/syncApplier.ts).
export const PROFILE_UPDATABLE_COLUMNS = new Set<string>([
  "name",
  "initials",
  "color",
  "searchForMatches",
]);

const SQL_EXPRESSION = Symbol("sqlExpression");

export interface SqlExpression {
  [SQL_EXPRESSION]: true;
  sql: string;
}

export function sqlExpression(sql: string): SqlExpression {
  return { [SQL_EXPRESSION]: true, sql };
}

export function buildUpdateClause(
  allowed: Set<string>,
  updates: Record<string, any>,
): { setClause: string; values: any[] } | null {
  const keys = Object.keys(updates).filter((k) => allowed.has(k));
  const dropped = Object.keys(updates).filter((k) => !allowed.has(k));
  if (dropped.length > 0) {
    console.warn(`[DB] Dropped disallowed update keys: ${dropped.join(", ")}`);
  }
  if (keys.length === 0) return null;
  const values: any[] = [];
  const setClause = keys
    .map((k) => {
      const value = updates[k];
      if (isSqlExpression(value)) {
        return `${k} = ${value.sql}`;
      }
      values.push(value);
      return `${k} = ?`;
    })
    .join(", ");
  return { setClause, values };
}

function isSqlExpression(value: unknown): value is SqlExpression {
  return (
    value !== null &&
    typeof value === "object" &&
    (value as { [SQL_EXPRESSION]?: unknown })[SQL_EXPRESSION] === true &&
    typeof (value as { sql?: unknown }).sql === "string"
  );
}
