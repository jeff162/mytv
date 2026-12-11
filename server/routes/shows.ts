/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import { apiRouter } from "../apiRouter";
import crypto from "crypto";
import { db } from "../db";
import { authMiddleware, type AuthedRequest } from "../auth";
import { buildUpdateClause, SHOW_UPDATABLE_COLUMNS, sqlExpression } from "../updateClause";
import { cleanupCachedImage } from "../imageCache";
import { refreshRecommendationDetails } from "../services/recommendationDetails";
import { fetchTitleDetailsWithProviders, tmdbApiKey, tmdbPosterProxyUrl } from "../services/tmdb";
import { recordServerSyncOperation } from "../services/syncLog";
import {
  hasMarkedShow,
  listEpisodeMarks,
  readEpisodeMarkEdits,
  recordEpisodeMarks,
} from "../services/episodeMarks";
import { listShows, listSources } from "../services/profileSnapshot";
import { availableSinceAfterRefresh } from "../../src/lib/movieAvailability";
import { todayCalendarDate } from "../../src/lib/utils";
import {
  editedFields,
  fieldEditTimes,
  newerFields,
  recordFieldEdits,
  requestEditTime,
} from "../services/fieldEdits";
import type { ShowRow } from "../db/types";
import { specialsWatched, type EpisodeMark } from "../../src/lib/episodeMarks";
import type { Source } from "../../src/lib/types";
import { findInvalidTimestampField } from "../timestamps";
import {
  isStaleShowProgressEdit,
  isStaleWatchLater,
  STALE_SHOW_PROGRESS,
  STALE_WATCH_LATER,
  VERSIONED_PROGRESS_FIELDS,
  watchedBeatsWatchLater,
} from "../showProgress";
import { isValidRating, RATING_FORMAT_ERROR } from "../../src/lib/showRating";
import { isShowStatus, SHOW_STATUS_ERROR } from "../../src/lib/showStatus";
import { readMediaType } from "../../src/lib/titleIdentity";

const router = apiRouter();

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
  if (status != null && !isShowStatus(status)) {
    return res.status(400).json({ error: SHOW_STATUS_ERROR });
  }
  const mediaType = readMediaType(rawMediaType);
  if (!mediaType) return res.status(400).json({ error: "mediaType must be tv or movie" });
  const id = typeof requestedId === "string" && requestedId ? requestedId : crypto.randomUUID();
  const posterProxy =
    posterUrl && !posterUrl.includes("/api/image-proxy")
      ? `/api/image-proxy?url=${encodeURIComponent(posterUrl)}`
      : posterUrl || "";

  // The same create arriving again, from an offline replay whose first send
  // the server applied but never answered, is answered as before and
  // changes nothing.
  if (selectShowForSync(id, req.profileId)) {
    return res.json({ id, ...req.body, mediaType, posterUrl: posterProxy });
  }

  const now = Date.now();
  const specials = specialsWatched(currentSeason, currentEpisode, now);
  // Every column is stated, because an upgraded database keeps the defaults
  // it was created with.
  const stmt = db.prepare(`
    INSERT INTO shows (id, userId, profileId, title, service, mediaType, tmdbId, currentSeason, currentEpisode, progressVersion, status, posterUrl, nextEpisodeReleaseDate, lastAiredDate, totalSeasons, totalEpisodes, tmdbData, isArchived, lastAcknowledgedEpisode, rating, suggestToOthers, comments, lastWatchedAt, createdAt, updatedAt, availableSince, watchingSpecials)
    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
  `);
  stmt.run(
    id,
    req.accountId,
    req.profileId,
    title,
    service,
    mediaType,
    tmdbId,
    specials ? 1 : (currentSeason ?? 1),
    specials ? 0 : (currentEpisode ?? 0),
    1,
    status ?? "watching",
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
    null,
    now,
    now,
    null,
    0,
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
  if (row && specials)
    recordEpisodeMarks(req.accountId ?? "local", row.profileId, id, specials, req);
  res.json({ id, ...req.body, mediaType, posterUrl: posterProxy });
});

// `marks` are edits of the show's episode marks that go with the change, so a
// position refused as stale takes them with it: those cleared by moving back
// would otherwise be lost with the position where it was. They may come alone.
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
  if (updates.status !== undefined && !isShowStatus(updates.status)) {
    return res.status(400).json({ error: SHOW_STATUS_ERROR });
  }
  if (typeof updates.suggestToOthers === "boolean") {
    updates.suggestToOthers = updates.suggestToOthers ? 1 : 0;
  }
  if (updates.suggestToOthers !== undefined && ![0, 1].includes(updates.suggestToOthers)) {
    return res.status(400).json({ error: "suggestToOthers must be true or false" });
  }
  if (typeof updates.watchingSpecials === "boolean") {
    updates.watchingSpecials = updates.watchingSpecials ? 1 : 0;
  }
  if (updates.watchingSpecials !== undefined && ![0, 1].includes(updates.watchingSpecials)) {
    return res.status(400).json({ error: "watchingSpecials must be true or false" });
  }

  // The server owns progressVersion; clients send the version they last
  // saw as baseVersions.progress instead.
  const baseProgressVersion = readBaseProgressVersion(updates.baseVersions);
  delete updates.baseVersions;
  delete updates.progressVersion;

  const { editedAt, replayed } = requestEditTime(req);
  const marks = readEpisodeMarkEdits(id, updates.marks);
  if (!marks) return res.status(400).json({ error: "marks must be episode marks" });
  delete updates.marks;
  // Not a position, so it moves nothing (see specialsWatched).
  const specials = specialsWatched(updates.currentSeason, updates.currentEpisode, editedAt);
  if (specials) {
    marks.push(...specials);
    delete updates.currentSeason;
    delete updates.currentEpisode;
  }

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

  const profileId = req.profileId ?? "";
  if (!hasMarkedShow(profileId, id)) return res.json({ success: true });

  // An edit replayed from the web's offline queue keeps only the fields
  // nobody has edited since it was made, as a device's pushed edit does; a
  // versioned progress edit was judged above.
  const kept = replayed
    ? newerFields(
        updates,
        fieldEditTimes(profileId, "show", id),
        editedAt,
        changesProgress && baseProgressVersion != null ? VERSIONED_PROGRESS_FIELDS : undefined,
      )
    : updates;

  // Watching something or archiving also sets lastWatchedAt, which a
  // replayed edit never moves back. An undo sends its own, which may be null.
  if (
    kept.currentEpisode !== undefined ||
    kept.currentSeason !== undefined ||
    kept.isArchived === 1 ||
    marks.some((mark) => mark.state === "watched")
  ) {
    if (updates.lastWatchedAt === undefined) {
      kept.lastWatchedAt = sqlExpression(`MAX(COALESCE(lastWatchedAt, 0), ${editedAt})`);
    }
  }
  if (kept.currentEpisode !== undefined || kept.currentSeason !== undefined) {
    kept.progressVersion = sqlExpression("progressVersion + 1");
    if (watchedBeatsWatchLater(updates, selectShowForSync(id, profileId))) kept.status = "watching";
  }

  const built = buildUpdateClause(SHOW_UPDATABLE_COLUMNS, kept);
  if (!built && marks.length === 0) return res.json({ success: true, status: "no updates" });
  const refusedMarks = db.transaction(() => {
    if (built) {
      // updatedAt never goes back, as in sync: a replayed edit is older.
      db.prepare(
        `UPDATE shows SET ${built.setClause}, updatedAt = MAX(COALESCE(updatedAt, 0), ?) WHERE id = ? AND profileId = ?`,
      ).run(...built.values, editedAt, id, profileId);
      recordFieldEdits(profileId, "show", id, editedFields(kept, SHOW_UPDATABLE_COLUMNS), editedAt);
      const row = selectShowForSync(id, profileId);
      if (row) {
        recordServerSyncOperation({
          accountId: req.accountId ?? "local",
          profileId,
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
    return recordEpisodeMarks(req.accountId ?? "local", profileId, id, marks, req);
  })();
  if (refusedMarks > 0) return res.json({ success: true, refusedMarks });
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
    watchingSpecials: row.watchingSpecials === 1,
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
