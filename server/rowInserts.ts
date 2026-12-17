/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// The one place a show, source or recommendation row is inserted. Every
// column is written, with the default here for one the caller leaves out
// or sends as null, because an upgraded database keeps the column defaults
// it was created with. Each row is typed as the table's whole row, so a
// column added to the row type has to be given a default here.

import type { RunResult } from "better-sqlite3";
import { db } from "./db";
import type { RecommendationRow, ShowRow, SourceRow } from "./db/types";

/**
 * What to do when the id is already taken: fail, or keep that row. There is
 * no replacing it: a write that means to change a row updates it, so an
 * insert whose id turns out to be another row's never overwrites that row.
 */
export type OnConflict = "fail" | "ignore";

type NewRow<Row, Required extends keyof Row> = Pick<Row, Required> & {
  [Column in Exclude<keyof Row, Required>]?: Row[Column] | null;
};

export type NewShow = NewRow<ShowRow, "id" | "profileId" | "title" | "mediaType">;
export type NewSource = NewRow<SourceRow, "id" | "profileId" | "name" | "type">;
export type NewRecommendation = NewRow<
  RecommendationRow,
  "id" | "profileId" | "title" | "mediaType"
>;

export function insertShow(show: NewShow, onConflict: OnConflict = "fail"): RunResult {
  const now = Date.now();
  const row: ShowRow = {
    id: show.id,
    profileId: show.profileId,
    title: show.title,
    service: show.service ?? null,
    mediaType: show.mediaType,
    tmdbId: show.tmdbId ?? null,
    currentSeason: show.currentSeason ?? 1,
    currentEpisode: show.currentEpisode ?? 0,
    progressVersion: show.progressVersion ?? 1,
    status: show.status ?? "watching",
    posterUrl: show.posterUrl ?? null,
    nextEpisodeReleaseDate: show.nextEpisodeReleaseDate ?? null,
    lastAiredDate: show.lastAiredDate ?? null,
    totalSeasons: show.totalSeasons ?? null,
    totalEpisodes: show.totalEpisodes ?? null,
    tmdbData: show.tmdbData ?? null,
    isArchived: show.isArchived ?? 0,
    lastAcknowledgedEpisode: show.lastAcknowledgedEpisode ?? null,
    rating: show.rating ?? null,
    suggestToOthers: show.suggestToOthers ?? 0,
    comments: show.comments ?? null,
    lastWatchedAt: show.lastWatchedAt ?? null,
    // A row without its creation time is dated by its last change.
    createdAt: show.createdAt ?? show.updatedAt ?? now,
    updatedAt: show.updatedAt ?? now,
    availableSince: show.availableSince ?? null,
    watchingSpecials: show.watchingSpecials ?? 0,
  };
  return insertRow("shows", row, onConflict);
}

export function insertSource(source: NewSource, onConflict: OnConflict = "fail"): RunResult {
  const row: SourceRow = {
    id: source.id,
    profileId: source.profileId,
    name: source.name,
    type: source.type,
    isActive: source.isActive ?? 1,
    networkName: source.networkName ?? null,
    aliasForSourceId: source.aliasForSourceId ?? null,
    providedBySourceId: source.providedBySourceId ?? null,
    suspendedAt: source.suspendedAt ?? null,
    detailsVersion: source.detailsVersion ?? 1,
    availabilityVersion: source.availabilityVersion ?? 1,
    relationshipVersion: source.relationshipVersion ?? 1,
    updatedAt: source.updatedAt ?? Date.now(),
  };
  return insertRow("sources", row, onConflict);
}

export function insertRecommendation(
  recommendation: NewRecommendation,
  onConflict: OnConflict = "fail",
): RunResult {
  const now = Date.now();
  const row: RecommendationRow = {
    id: recommendation.id,
    profileId: recommendation.profileId,
    title: recommendation.title,
    notes: recommendation.notes ?? null,
    service: recommendation.service ?? null,
    mediaType: recommendation.mediaType,
    tmdbId: recommendation.tmdbId ?? null,
    posterUrl: recommendation.posterUrl ?? null,
    tmdbData: recommendation.tmdbData ?? null,
    createdAt: recommendation.createdAt ?? recommendation.updatedAt ?? now,
    updatedAt: recommendation.updatedAt ?? recommendation.createdAt ?? now,
  };
  return insertRow("recommendations", row, onConflict);
}

const VERBS: Record<OnConflict, string> = {
  fail: "INSERT",
  ignore: "INSERT OR IGNORE",
};

const statements = new Map<string, ReturnType<typeof db.prepare>>();

function insertRow(table: string, row: object, onConflict: OnConflict): RunResult {
  const columns = Object.keys(row);
  const key = `${onConflict} ${table} ${columns.join(",")}`;
  let statement = statements.get(key);
  if (!statement) {
    statement = db.prepare(
      `${VERBS[onConflict]} INTO ${table} (${columns.join(", ")}) VALUES (${columns.map((c) => `@${c}`).join(", ")})`,
    );
    statements.set(key, statement);
  }
  return statement.run(row);
}
