/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import { Router } from "express";
import crypto from "crypto";
import { db } from "../db";
import { authMiddleware, type AuthedRequest } from "../auth";
import { buildUpdateClause, SHOW_UPDATABLE_COLUMNS, sqlExpression } from "../updateClause";
import { cleanupCachedImage } from "../imageCache";
import { refreshRecommendationDetails } from "../services/recommendationDetails";
import { fetchTitleDetailsWithProviders, tmdbApiKey, tmdbPosterProxyUrl } from "../services/tmdb";
import { recordServerSyncOperation } from "../services/syncLog";
import { listEpisodeMarks } from "../services/episodeMarks";
import { listShows, listSources } from "../services/profileSnapshot";
import { availableSinceAfterRefresh } from "../../src/lib/movieAvailability";
import { todayCalendarDate } from "../../src/lib/utils";
import { editedFields, recordFieldEdits } from "../services/fieldEdits";
import type { ShowRow } from "../db/types";
import type { EpisodeMark } from "../../src/lib/episodeMarks";
import type { Source } from "../../src/lib/types";
import { findInvalidTimestampField } from "../timestamps";
import {
  isStaleShowProgressEdit,
  isStaleWatchLater,
  STALE_SHOW_PROGRESS,
  STALE_WATCH_LATER,
} from "../showProgress";
import { isValidRating, RATING_FORMAT_ERROR } from "../../src/lib/showRating";
import { readMediaType } from "../../src/lib/titleIdentity";

const router = Router();

// Re-fetch TMDB metadata for every show, movie and recommendation in the
// active profile. A movie's season and episode columns stay empty, so the
// COALESCEs keep them so. A movie's availableSince is worked out from its
// stored and new providers (`availableSinceAfterRefresh`), and is the one
// column here that a refresh clears. Iterates serially — TMDB rate-limits aggressively, and serial
// requests keep us under their per-second cap without bookkeeping.
router.post("/api/shows/refresh", authMiddleware, async (req: AuthedRequest, res) => {
  if (!tmdbApiKey()) return res.status(400).json({ error: "TMDB API Key not configured" });

  const shows = db
    .prepare(
      "SELECT id, mediaType, tmdbId, title, currentSeason, tmdbData, availableSince FROM shows WHERE profileId = ? AND tmdbId IS NOT NULL",
    )
    .all(req.profileId) as Pick<
    ShowRow,
    "id" | "mediaType" | "tmdbId" | "title" | "currentSeason" | "tmdbData" | "availableSince"
  >[];
  const sources = listSources(req.accountId, req.profileId) as Source[];

  let updatedCount = 0;
  for (const show of shows) {
    if (show.tmdbId == null) continue; // SQL filter already handles this; the guard narrows TS.
    try {
      const details = await fetchTitleDetailsWithProviders(
        show.mediaType,
        show.tmdbId,
        show.currentSeason,
      );
      if (!details) continue;

      const nextEpisodeDate = details.next_episode_to_air
        ? details.next_episode_to_air.air_date
        : null;
      const lastAiredDate = details.last_episode_to_air
        ? details.last_episode_to_air.air_date
        : null;
      const posterUrl = tmdbPosterProxyUrl(details.poster_path);

      // The title follows TMDB's, as Flutter's refresh does: a title
      // with a TMDB id came from TMDB and is never typed, so a rename
      // there reaches the library. The show's service is left alone: it
      // is the user's choice, and TMDB's top provider may not be one of
      // their sources.
      //
      // Unlike user edits, this deliberately leaves updatedAt alone.
      // updatedAt is the last-write-wins clock for user-editable fields
      // in sync, so bumping it here let a background metadata refresh
      // beat device edits made before it but pushed after. Devices pick
      // up refreshed metadata from the canonical show snapshot instead.
      const updateStmt = db.prepare(`
        UPDATE shows
        SET
          title = COALESCE(NULLIF(TRIM(?), ''), title),
          nextEpisodeReleaseDate = COALESCE(?, nextEpisodeReleaseDate),
          lastAiredDate = COALESCE(?, lastAiredDate),
          totalSeasons = COALESCE(?, totalSeasons),
          totalEpisodes = COALESCE(?, totalEpisodes),
          tmdbData = COALESCE(?, tmdbData),
          posterUrl = COALESCE(?, posterUrl),
          availableSince = ?
        WHERE id = ?
      `);
      const availableSince =
        show.mediaType === "movie"
          ? availableSinceAfterRefresh({
              previousTmdbData: show.tmdbData,
              nextTmdbData: details,
              availableSince: show.availableSince,
              sources,
              now: Date.now(),
              today: todayCalendarDate(),
            })
          : null;
      updateStmt.run(
        details.name ?? details.title ?? null,
        nextEpisodeDate,
        lastAiredDate,
        details.number_of_seasons ?? null,
        details.number_of_episodes ?? null,
        JSON.stringify(details),
        posterUrl,
        availableSince,
        show.id,
      );
      updatedCount++;
    } catch (e) {
      console.error(`Failed to refresh show ${show.title}:`, e);
    }
  }

  // Recommendations keep TMDB details too, for their cards' details line.
  const updatedRecommendations = await refreshRecommendationDetails(req.profileId!);

  res.json({ success: true, updatedCount, updatedRecommendations });
});

router.get("/api/shows", authMiddleware, (req: AuthedRequest, res) => {
  const marks = new Map<string, EpisodeMark[]>();
  for (const mark of listEpisodeMarks(req.profileId)) {
    marks.set(mark.showId, [...(marks.get(mark.showId) ?? []), mark]);
  }
  const shows = listShows(req.profileId) as ShowRow[];
  res.json(
    shows.map((show) => (marks.has(show.id) ? { ...show, marks: marks.get(show.id) } : show)),
  );
});

router.post("/api/shows", authMiddleware, (req: AuthedRequest, res) => {
  const {
    id: requestedId,
    title,
    service,
    mediaType: rawMediaType,
    tmdbId,
    currentSeason,
    currentEpisode,
    status,
    posterUrl,
    nextEpisodeReleaseDate,
    lastAiredDate,
    totalSeasons,
    totalEpisodes,
    tmdbData,
    isArchived,
    lastAcknowledgedEpisode,
    rating,
    suggestToOthers,
    comments,
  } = req.body;
  if (rating !== undefined && !isValidRating(rating)) {
    return res.status(400).json({ error: RATING_FORMAT_ERROR });
  }
  const mediaType = readMediaType(rawMediaType);
  if (!mediaType) return res.status(400).json({ error: "mediaType must be tv or movie" });
  const id = typeof requestedId === "string" && requestedId ? requestedId : crypto.randomUUID();
  const posterProxy =
    posterUrl && !posterUrl.includes("/api/image-proxy")
      ? `/api/image-proxy?url=${encodeURIComponent(posterUrl)}`
      : posterUrl || "";

  const stmt = db.prepare(`
    INSERT INTO shows (id, userId, profileId, title, service, mediaType, tmdbId, currentSeason, currentEpisode, status, posterUrl, nextEpisodeReleaseDate, lastAiredDate, totalSeasons, totalEpisodes, tmdbData, isArchived, lastAcknowledgedEpisode, rating, suggestToOthers, comments)
    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
  `);
  stmt.run(
    id,
    req.accountId,
    req.profileId,
    title,
    service,
    mediaType,
    tmdbId,
    currentSeason,
    currentEpisode,
    status,
    posterProxy,
    nextEpisodeReleaseDate,
    lastAiredDate || null,
    totalSeasons || null,
    totalEpisodes || null,
    tmdbData ? JSON.stringify(tmdbData) : null,
    isArchived ? 1 : 0,
    lastAcknowledgedEpisode || null,
    rating || null,
    suggestToOthers ? 1 : 0,
    comments || null,
  );
  const row = selectShowForSync(id, req.profileId);
  if (row) {
    recordServerSyncOperation({
      accountId: req.accountId ?? "local",
      profileId: req.profileId ?? row.profileId,
      entityType: "show",
      entityId: id,
      action: "create",
      payload: showSyncPayload(row),
      createdAt: row.updatedAt,
      requestMethod: req.method,
      requestUrl: req.originalUrl,
    });
  }
  res.json({ id, ...req.body, mediaType, posterUrl: posterProxy });
});

router.patch("/api/shows/:id", authMiddleware, (req: AuthedRequest, res) => {
  const { id } = req.params;
  const updates = req.body;
  const invalidTimestamp = findInvalidTimestampField(updates ?? {});
  if (invalidTimestamp) {
    return res.status(400).json({ error: `${invalidTimestamp} must be epoch milliseconds` });
  }
  if (updates.rating !== undefined && !isValidRating(updates.rating)) {
    return res.status(400).json({ error: RATING_FORMAT_ERROR });
  }
  if (typeof updates.suggestToOthers === "boolean") {
    updates.suggestToOthers = updates.suggestToOthers ? 1 : 0;
  }
  if (updates.suggestToOthers !== undefined && ![0, 1].includes(updates.suggestToOthers)) {
    return res.status(400).json({ error: "suggestToOthers must be true or false" });
  }

  // The server owns progressVersion; clients send the version they last
  // saw as baseVersions.progress instead.
  const baseProgressVersion = readBaseProgressVersion(updates.baseVersions);
  delete updates.baseVersions;
  delete updates.progressVersion;

  const changesProgress =
    updates.currentEpisode !== undefined || updates.currentSeason !== undefined;
  if (changesProgress && baseProgressVersion != null) {
    const existing = selectShowForSync(id, req.profileId);
    if (existing && isStaleShowProgressEdit(updates, baseProgressVersion, existing)) {
      return res.status(409).json({ error: STALE_SHOW_PROGRESS, show: showSyncPayload(existing) });
    }
  }

  if (updates.status === "want-to-watch") {
    const existing = selectShowForSync(id, req.profileId);
    if (existing && isStaleWatchLater(updates, baseProgressVersion, existing)) {
      return res.status(409).json({ error: STALE_WATCH_LATER, show: showSyncPayload(existing) });
    }
  }

  // If updating progress OR archiving, also update lastWatchedAt
  if (
    updates.currentEpisode !== undefined ||
    updates.currentSeason !== undefined ||
    updates.isArchived === 1
  ) {
    if (!updates.lastWatchedAt) {
      updates.lastWatchedAt = Date.now();
    }
  }
  if (changesProgress) {
    updates.progressVersion = sqlExpression("progressVersion + 1");
  }

  const built = buildUpdateClause(SHOW_UPDATABLE_COLUMNS, updates);
  if (!built) return res.json({ success: true, status: "no updates" });
  const stmt = db.prepare(
    `UPDATE shows SET ${built.setClause}, updatedAt = ? WHERE id = ? AND profileId = ?`,
  );
  const editedAt = Date.now();
  const result = stmt.run(...built.values, editedAt, id, req.profileId);
  if (result.changes > 0) {
    recordFieldEdits(
      req.profileId ?? "",
      "show",
      id,
      editedFields(updates, SHOW_UPDATABLE_COLUMNS),
      editedAt,
    );
    const row = selectShowForSync(id, req.profileId);
    if (row) {
      recordServerSyncOperation({
        accountId: req.accountId ?? "local",
        profileId: req.profileId ?? row.profileId,
        entityType: "show",
        entityId: id,
        action: "update",
        payload: showSyncPayload(row),
        createdAt: row.updatedAt,
        requestMethod: req.method,
        requestUrl: req.originalUrl,
      });
    }
  }
  res.json({ success: true });
});

router.delete("/api/shows/:id", authMiddleware, (req: AuthedRequest, res) => {
  const show = selectShowForSync(req.params.id, req.profileId);
  const result = db
    .prepare("DELETE FROM shows WHERE id = ? AND profileId = ?")
    .run(req.params.id, req.profileId);

  if (show && show.posterUrl) {
    cleanupCachedImage(show.posterUrl);
  }
  if (show && result.changes > 0) {
    recordServerSyncOperation({
      accountId: req.accountId ?? "local",
      profileId: req.profileId ?? show.profileId,
      entityType: "show",
      entityId: req.params.id,
      action: "delete",
      payload: {
        id: req.params.id,
        profileId: show.profileId,
        updatedAt: Date.now(),
      },
      requestMethod: req.method,
      requestUrl: req.originalUrl,
    });
  }

  res.json({ success: true });
});

function selectShowForSync(id: string, profileId: string | undefined): ShowRow | null {
  if (!profileId) return null;
  return (
    (db.prepare("SELECT * FROM shows WHERE id = ? AND profileId = ?").get(id, profileId) as
      ShowRow | undefined) ?? null
  );
}

function showSyncPayload(row: ShowRow): Record<string, unknown> {
  return {
    ...row,
    isArchived: row.isArchived === 1,
    suggestToOthers: row.suggestToOthers === 1,
    tmdbData: parseJsonColumn(row.tmdbData),
  };
}

function readBaseProgressVersion(baseVersions: unknown): number | null {
  if (!baseVersions || typeof baseVersions !== "object") return null;
  const progress = (baseVersions as { progress?: unknown }).progress;
  return typeof progress === "number" && Number.isFinite(progress) ? progress : null;
}

function parseJsonColumn(value: string | null): unknown {
  if (!value) return null;
  try {
    return JSON.parse(value);
  } catch {
    return value;
  }
}

export default router;
