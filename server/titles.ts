/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// What MyTV knows about a show or movie from TMDB is kept once, in `titles`,
// and shared by every profile's shows and recommendations with that media
// type and TMDB id (ADR-027).
//
// - Read a show or recommendation with SHOW_SELECT or RECOMMENDATION_SELECT,
//   which join the two and give the row clients, sync and backups know.
//   Selecting from the table alone misses the title's details.
// - Details come from TMDB, here or through a device
//   (services/fetchedTitles.ts), or inside a row the web app or a backup
//   sends (`offerTitleDetails`). Those do not say when they were fetched, so
//   they fill in what the title lacks and never replace what it has. Sync
//   carries a row without them (`withoutTitleFields`), and titles on their
//   own (services/titleSync.ts).
// - A title no row uses is removed by triggers (`createTitleTriggers` in
//   database-migrations.ts), so no path that deletes a row has to remember.
// - A row without a TMDB id has no title row, only its own `title`.

import { db } from "./db";
import type { StoredRecommendationRow, StoredShowRow, TitleRow } from "./db/types";
import { parseTitleDetails, titleFieldsFromDetails, withEpisodesFrom } from "./titleDetails";
import type { TitleCopy, TitleUse } from "./titleFreshness";
import type { MediaType } from "../src/lib/titleIdentity";

// Listed through the row types, so a column added to one has to be added here.
const SHOW_COLUMNS = Object.keys({
  id: true,
  profileId: true,
  service: true,
  mediaType: true,
  tmdbId: true,
  currentSeason: true,
  currentEpisode: true,
  progressVersion: true,
  status: true,
  isArchived: true,
  lastAcknowledgedEpisode: true,
  rating: true,
  suggestToOthers: true,
  comments: true,
  lastWatchedAt: true,
  createdAt: true,
  updatedAt: true,
  availableSince: true,
  watchingSpecials: true,
} satisfies Record<Exclude<keyof StoredShowRow, "title">, true>);

const RECOMMENDATION_COLUMNS = Object.keys({
  id: true,
  profileId: true,
  notes: true,
  service: true,
  mediaType: true,
  tmdbId: true,
  createdAt: true,
  updatedAt: true,
} satisfies Record<Exclude<keyof StoredRecommendationRow, "title">, true>);

/** The fields a show carries in payloads and backups that its title row holds. */
export const TITLE_FIELDS = [
  "posterUrl",
  "nextEpisodeReleaseDate",
  "lastAiredDate",
  "totalSeasons",
  "totalEpisodes",
  "tmdbData",
] as const;

function selectWithTitle(table: string, columns: string[], titleColumns: readonly string[]) {
  return `SELECT ${columns.map((column) => `${table}.${column}`).join(", ")},
    COALESCE(titles.title, ${table}.title) AS title,
    ${titleColumns.map((column) => `titles.${column}`).join(", ")}
    FROM ${table} LEFT JOIN titles
      ON titles.mediaType = ${table}.mediaType AND titles.tmdbId = ${table}.tmdbId`;
}

/** Reads `ShowRow`s. Add a WHERE clause that names its columns as `shows.…`. */
export const SHOW_SELECT = selectWithTitle("shows", SHOW_COLUMNS, TITLE_FIELDS);

/** Reads `RecommendationRow`s. Add a WHERE clause that names its columns as `recommendations.…`. */
export const RECOMMENDATION_SELECT = selectWithTitle("recommendations", RECOMMENDATION_COLUMNS, [
  "posterUrl",
  "tmdbData",
]);

export type OfferedTitleFields = { [Field in (typeof TITLE_FIELDS)[number]]?: unknown };

/** The stored title, its row created if a show or recommendation uses it and it has none. */
export function usedTitle(mediaType: MediaType, tmdbId: number): TitleRow | undefined {
  const key = { mediaType, tmdbId };
  db.prepare(
    `INSERT OR IGNORE INTO titles (mediaType, tmdbId)
     SELECT @mediaType, @tmdbId
     WHERE EXISTS (SELECT 1 FROM shows WHERE mediaType = @mediaType AND tmdbId = @tmdbId)
        OR EXISTS (SELECT 1 FROM recommendations WHERE mediaType = @mediaType AND tmdbId = @tmdbId)`,
  ).run(key);
  return db
    .prepare("SELECT * FROM titles WHERE mediaType = @mediaType AND tmdbId = @tmdbId")
    .get(key) as TitleRow | undefined;
}

/**
 * Takes the details that came inside a show or recommendation, once its row
 * is stored. A title that has details keeps them, taking only the episodes
 * of seasons it has none for; otherwise it takes what is offered.
 */
export function offerTitleDetails(
  mediaType: MediaType,
  tmdbId: number,
  offered: OfferedTitleFields,
): void {
  const stored = usedTitle(mediaType, tmdbId);
  if (!stored) return;
  const details = parseTitleDetails(offered.tmdbData);
  // Every profile would see another title's details, so check whose they are.
  if (typeof details?.id === "number" && details.id !== stored.tmdbId) return;

  const storedDetails = parseTitleDetails(stored.tmdbData);
  if (storedDetails) {
    const filled = JSON.stringify(withEpisodesFrom(storedDetails, details));
    if (filled !== stored.tmdbData) {
      db.prepare("UPDATE titles SET tmdbData = ? WHERE mediaType = ? AND tmdbId = ?").run(
        filled,
        mediaType,
        tmdbId,
      );
    }
    return;
  }

  // No profile's availableSince changes here: it marks a movie's details
  // changing from not available to available, and there were none.
  const fromDetails = details ? titleFieldsFromDetails(details) : null;
  updateTitle(mediaType, tmdbId, {
    title: fromDetails?.title ?? null,
    posterUrl: text(offered.posterUrl),
    nextEpisodeReleaseDate:
      text(offered.nextEpisodeReleaseDate) ?? fromDetails?.nextEpisodeReleaseDate ?? null,
    lastAiredDate: text(offered.lastAiredDate) ?? fromDetails?.lastAiredDate ?? null,
    totalSeasons: count(offered.totalSeasons) ?? fromDetails?.totalSeasons ?? null,
    totalEpisodes: count(offered.totalEpisodes) ?? fromDetails?.totalEpisodes ?? null,
    tmdbData: details ? JSON.stringify(details) : null,
    watchRegion: fromDetails?.watchRegion ?? null,
    fetchedAt: null,
  });
}

/**
 * Offers the details an edit of a stored row carries. They describe the title
 * the edit names, or the row's own when it names none, so those of an edit
 * whose TMDB id lost to a newer one are left out.
 */
export function offerEditedDetails(
  table: "shows" | "recommendations",
  id: string,
  profileId: string,
  edit: Record<string, unknown>,
): void {
  const row = db
    .prepare(`SELECT mediaType, tmdbId FROM ${table} WHERE id = ? AND profileId = ?`)
    .get(id, profileId) as Pick<StoredShowRow, "mediaType" | "tmdbId"> | undefined;
  if (!row || row.tmdbId == null) return;
  if (edit.tmdbId !== undefined && edit.tmdbId !== row.tmdbId) return;
  if (edit.mediaType !== undefined && edit.mediaType !== row.mediaType) return;
  offerTitleDetails(row.mediaType, row.tmdbId, edit);
}

/** Whether [values] carries any field its title row holds. */
export function hasTitleField(values: Record<string, unknown>): boolean {
  return TITLE_FIELDS.some((field) => Object.hasOwn(values, field));
}

/** Writes a title's fields, keeping the stored value of one that is null. */
export function updateTitle(
  mediaType: MediaType,
  tmdbId: number,
  fields: Omit<TitleRow, "mediaType" | "tmdbId">,
): void {
  const set = Object.keys(fields).map((field) => `${field} = COALESCE(@${field}, ${field})`);
  db.prepare(
    `UPDATE titles SET ${set.join(", ")} WHERE mediaType = @mediaType AND tmdbId = @tmdbId`,
  ).run({ ...fields, mediaType, tmdbId });
}

/** Gives a title a poster, when its details have not brought one. */
export function updatePoster(mediaType: MediaType, tmdbId: number, posterUrl: string): void {
  usedTitle(mediaType, tmdbId);
  db.prepare("UPDATE titles SET posterUrl = ? WHERE mediaType = ? AND tmdbId = ?").run(
    posterUrl,
    mediaType,
    tmdbId,
  );
}

export type ListedTitle = TitleCopy & Pick<TitleRow, "mediaType" | "tmdbId">;

/** Every title a profile's shows and recommendations use, without its details. */
export function listProfileTitles(profileId: string): ListedTitle[] {
  const rows = db
    .prepare(
      `SELECT used.mediaType, used.tmdbId, titles.watchRegion, titles.fetchedAt,
              titles.tmdbData IS NOT NULL AS hasDetails, titles.posterUrl IS NOT NULL AS hasPoster
       FROM (
         SELECT mediaType, tmdbId FROM shows WHERE profileId = @profileId AND tmdbId IS NOT NULL
         UNION
         SELECT mediaType, tmdbId FROM recommendations WHERE profileId = @profileId AND tmdbId IS NOT NULL
       ) used
       LEFT JOIN titles ON titles.mediaType = used.mediaType AND titles.tmdbId = used.tmdbId
       ORDER BY used.mediaType, used.tmdbId`,
    )
    .all({ profileId }) as Array<
    Omit<ListedTitle, "hasDetails" | "hasPoster"> & { hasDetails: 0 | 1; hasPoster: 0 | 1 }
  >;
  return rows.map((row) => ({
    ...row,
    hasDetails: row.hasDetails === 1,
    hasPoster: row.hasPoster === 1,
  }));
}

/** A profile's rows for a title. */
export function titleUses(profileId: string, mediaType: MediaType, tmdbId: number): TitleUse[] {
  const key = [profileId, mediaType, tmdbId];
  const where = "WHERE profileId = ? AND mediaType = ? AND tmdbId = ?";
  const shows = db.prepare(`SELECT status, isArchived FROM shows ${where}`).all(key) as Array<{
    status: string;
    isArchived: number;
  }>;
  const recommended = db.prepare(`SELECT 1 FROM recommendations ${where}`).get(key);
  return [
    ...shows.map(({ status, isArchived }) => ({ status, isArchived: !!isArchived })),
    ...(recommended ? (["recommendation"] as const) : []),
  ];
}

/** [row] as sync carries it: its title's details travel apart from it. */
export function withoutTitleFields(row: object): Record<string, unknown> {
  return Object.fromEntries(
    Object.entries(row).filter(([field]) => !(TITLE_FIELDS as readonly string[]).includes(field)),
  );
}

/** The posters of a profile's titles, read before its rows are deleted. */
export function profilePosterUrls(profileId: string | undefined): string[] {
  const rows = db
    .prepare(
      `SELECT DISTINCT posterUrl FROM titles WHERE posterUrl IS NOT NULL AND (
         EXISTS (SELECT 1 FROM shows
                 WHERE profileId = @profileId AND mediaType = titles.mediaType AND tmdbId = titles.tmdbId)
         OR EXISTS (SELECT 1 FROM recommendations
                    WHERE profileId = @profileId AND mediaType = titles.mediaType AND tmdbId = titles.tmdbId)
       )`,
    )
    .all({ profileId }) as Array<{ posterUrl: string }>;
  return rows.map((row) => row.posterUrl);
}

function text(value: unknown): string | null {
  return typeof value === "string" && value ? value : null;
}

function count(value: unknown): number | null {
  return typeof value === "number" && Number.isFinite(value) && value > 0 ? value : null;
}
