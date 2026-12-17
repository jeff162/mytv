/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import { apiRouter } from "../apiRouter";
import crypto from "crypto";
import { db } from "../db";
import { authMiddleware, type AuthedRequest } from "../auth";
import { cleanupCachedImage } from "../imageCache";
import { fetchTitleDetailsWithProviders } from "../services/tmdb";
import type { RecommendationRow, ShowRow } from "../db/types";
import { buildUpdateClause, RECOMMENDATION_UPDATABLE_COLUMNS } from "../updateClause";
import { recordServerSyncOperation } from "../services/syncLog";
import { recommendersOf, recordRecommender } from "../services/recommenders";
import { listRecommendations, showSyncPayload } from "../services/profileSnapshot";
import {
  editedFields,
  fieldEditTimes,
  newerFields,
  recordFieldEdits,
  requestEditTime,
} from "../services/fieldEdits";
import {
  fillRecommendationDetails,
  recommendationPayload,
} from "../services/recommendationDetails";
import { insertRecommendation, insertShow } from "../rowInserts";
import { readMediaType } from "../../src/lib/titleIdentity";

const router = apiRouter();

router.get("/api/recommendations", authMiddleware, (req: AuthedRequest, res) => {
  res.json(listRecommendations(req.profileId));
});

// Fills in a recommendation's stored TMDB details, for a card that has
// none yet. The scheduled refresh keeps them current after that.
router.post("/api/recommendations/:id/details", authMiddleware, async (req: AuthedRequest, res) => {
  const activeProfileId = req.profileId || "default";
  const rec = selectRecommendationForSync(req.params.id, activeProfileId);
  if (!rec) return res.status(404).json({ error: "Recommendation not found" });
  if (rec.tmdbId == null) return res.status(400).json({ error: "Recommendation has no TMDB id" });
  const tmdbData = await fillRecommendationDetails(
    rec.id,
    activeProfileId,
    rec.mediaType,
    rec.tmdbId,
  );
  if (!tmdbData) return res.status(502).json({ error: "TMDB details unavailable" });
  res.json({ tmdbData });
});

router.post("/api/recommendations", authMiddleware, (req: AuthedRequest, res) => {
  const activeProfileId = req.profileId || "default";
  // Who recommended it is saved through PUT /api/recommenders.
  const { id: requestedId, title, notes, service, tmdbId, posterUrl } = req.body;
  const mediaType = readMediaType(req.body.mediaType);
  if (!mediaType) return res.status(400).json({ error: "mediaType must be tv or movie" });
  const id = typeof requestedId === "string" && requestedId ? requestedId : crypto.randomUUID();
  // The same create arriving again from an offline replay changes nothing.
  if (selectRecommendationForSync(id, activeProfileId)) {
    return res.json({ id, ...req.body, mediaType });
  }
  insertRecommendation({
    id,
    profileId: activeProfileId,
    title,
    notes,
    service,
    mediaType,
    tmdbId: tmdbId || null,
    posterUrl: posterUrl || null,
  });
  const row = selectRecommendationForSync(id, activeProfileId);
  if (row) {
    recordServerSyncOperation({
      profileId: activeProfileId,
      entityType: "recommendation",
      entityId: id,
      action: "create",
      payload: recommendationSyncPayload(row),
      createdAt: row.updatedAt,
      requestMethod: req.method,
      requestUrl: req.originalUrl,
    });
  }
  res.json({ id, ...req.body, mediaType });
});

router.patch("/api/recommendations/:id", authMiddleware, (req: AuthedRequest, res) => {
  const activeProfileId = req.profileId || "default";
  const payload = req.body as Record<string, unknown>;
  if (payload.title !== undefined && (typeof payload.title !== "string" || !payload.title.trim())) {
    return res.status(400).json({ error: "title must be a non-empty string when provided" });
  }

  const updates: Record<string, unknown> = {};
  if (payload.title !== undefined) {
    updates.title = typeof payload.title === "string" ? payload.title.trim() : payload.title;
  }
  if (payload.notes !== undefined) updates.notes = payload.notes;
  if (payload.service !== undefined) updates.service = payload.service;
  if (payload.tmdbId !== undefined) updates.tmdbId = payload.tmdbId;
  if (payload.posterUrl !== undefined) updates.posterUrl = payload.posterUrl;

  if (!selectRecommendationForSync(req.params.id, activeProfileId)) {
    return res.status(404).json({ error: "Recommendation not found" });
  }
  // A replayed offline edit keeps only the fields nobody has edited since.
  const { editedAt, replayed } = requestEditTime(req);
  const kept = replayed
    ? newerFields(
        updates,
        fieldEditTimes(activeProfileId, "recommendation", req.params.id),
        editedAt,
      )
    : updates;
  const built = buildUpdateClause(RECOMMENDATION_UPDATABLE_COLUMNS, kept);
  if (!built) {
    return res.json({ success: true, status: "no updates" });
  }

  db.prepare(
    `UPDATE recommendations SET ${built.setClause}, updatedAt = MAX(COALESCE(updatedAt, 0), ?) WHERE id = ? AND profileId = ?`,
  ).run(...built.values, editedAt, req.params.id, activeProfileId);
  recordFieldEdits(
    activeProfileId,
    "recommendation",
    req.params.id,
    editedFields(kept, RECOMMENDATION_UPDATABLE_COLUMNS),
    editedAt,
  );
  const row = selectRecommendationForSync(req.params.id, activeProfileId);
  if (row) {
    recordServerSyncOperation({
      profileId: activeProfileId,
      entityType: "recommendation",
      entityId: req.params.id,
      action: "update",
      payload: recommendationSyncPayload(row),
      createdAt: row.updatedAt,
      requestMethod: req.method,
      requestUrl: req.originalUrl,
    });
  }
  res.json({ success: true });
});

router.delete("/api/recommendations/:id", authMiddleware, (req: AuthedRequest, res) => {
  const activeProfileId = req.profileId || "default";
  const rec = selectRecommendationForSync(req.params.id, activeProfileId);
  const result = db
    .prepare("DELETE FROM recommendations WHERE id = ? AND profileId = ?")
    .run(req.params.id, activeProfileId);
  if (rec && rec.posterUrl) {
    cleanupCachedImage(rec.posterUrl);
  }
  if (rec && result.changes > 0) {
    recordServerSyncOperation({
      profileId: activeProfileId,
      entityType: "recommendation",
      entityId: req.params.id,
      action: "delete",
      payload: {
        id: req.params.id,
        profileId: activeProfileId,
        updatedAt: Date.now(),
      },
      requestMethod: req.method,
      requestUrl: req.originalUrl,
    });
  }
  res.json({ success: true });
});

// Promote a recommendation to a real show. Looks up TMDB metadata
// for the row if a tmdbId is set, copies into shows with the
// recommendation's notes as the show's notes, copies its recommender
// rows to the show, and removes the rec.
//
// The show's service is the one the client sends (`service`): which of
// this profile's sources it will be watched on, picked as Add Show picks
// one. The recommendation's own service is where the recommender watches
// it, so it is never copied, and nothing is added to Sources. A movie has
// no service (architecture.md → Titles: TV and movies).
//
// The show's id comes from the client (`id`), as with POST /api/shows, so
// the client can list the show before the server answers, offline too.
router.post("/api/recommendations/:id/accept", authMiddleware, async (req: AuthedRequest, res) => {
  const activeProfileId = req.profileId || "default";
  const recId = req.params.id;
  const requestedId = req.body?.id;
  const newShowId =
    typeof requestedId === "string" && requestedId ? requestedId : crypto.randomUUID();
  // The same accept arriving again, from an offline replay whose first send
  // the server applied but never answered, finds its show made (and the
  // recommendation gone), and is answered as before. It is asked again after
  // the TMDB lookup, since the first send may finish while this one waits.
  const alreadyMade = () =>
    newShowId === requestedId &&
    db
      .prepare("SELECT 1 FROM shows WHERE id = ? AND profileId = ?")
      .get(newShowId, activeProfileId);
  if (alreadyMade()) return res.json({ success: true, showId: newShowId });
  const rec = db
    .prepare("SELECT * FROM recommendations WHERE id = ? AND profileId = ?")
    .get(recId, activeProfileId) as RecommendationRow | undefined;
  if (!rec) return res.status(404).json({ error: "Recommendation not found" });
  const requestedService = typeof req.body?.service === "string" ? req.body.service.trim() : "";
  const service = rec.mediaType === "movie" || !requestedService ? null : requestedService;

  let tmdbDataStr = null;
  let nextEpisodeDate = null;
  let lastAiredDate = null;
  let totalSeasons = null;
  let totalEpisodes = null;

  if (rec.tmdbId) {
    // Fresh details are stored as Add Show stores them (a show's with its
    // episode dates); the recommendation's stored details, which lack
    // those, are the fallback when TMDB can't be reached.
    const fresh = await fetchTitleDetailsWithProviders(rec.mediaType, rec.tmdbId);
    const details = fresh ?? parseJsonColumn(rec.tmdbData);
    if (details) {
      tmdbDataStr = JSON.stringify(details);
      nextEpisodeDate = details.next_episode_to_air ? details.next_episode_to_air.air_date : null;
      lastAiredDate = details.last_episode_to_air ? details.last_episode_to_air.air_date : null;
      totalSeasons = details.number_of_seasons ?? null;
      totalEpisodes = details.number_of_episodes ?? null;
    }
  }
  if (alreadyMade()) return res.json({ success: true, showId: newShowId });

  insertShow({
    id: newShowId,
    profileId: activeProfileId,
    title: rec.title,
    service,
    mediaType: rec.mediaType,
    tmdbId: rec.tmdbId || null,
    status: "want-to-watch",
    posterUrl: rec.posterUrl || null,
    tmdbData: tmdbDataStr,
    nextEpisodeReleaseDate: nextEpisodeDate,
    lastAiredDate,
    totalSeasons,
    totalEpisodes,
    comments: rec.notes?.trim() ? rec.notes : null,
  });

  // Read before the delete, which takes them with the recommendation.
  const recommenders = recommendersOf(activeProfileId, "recommendation", recId);
  db.prepare("DELETE FROM recommendations WHERE id = ? AND profileId = ?").run(
    recId,
    activeProfileId,
  );
  const show = db
    .prepare("SELECT * FROM shows WHERE id = ? AND profileId = ?")
    .get(newShowId, activeProfileId) as ShowRow | undefined;
  if (show) {
    recordServerSyncOperation({
      profileId: activeProfileId,
      entityType: "show",
      entityId: newShowId,
      action: "create",
      payload: showSyncPayload(show),
      createdAt: show.updatedAt,
      requestMethod: req.method,
      requestUrl: req.originalUrl,
    });
  }
  // The show keeps who recommended it, logged after the show's create so
  // a device pulls the show first.
  for (const recommender of recommenders) {
    recordRecommender({
      profileId: activeProfileId,
      parentKind: "show",
      parentId: newShowId,
      contactId: recommender.contactId,
      name: recommender.name,
      requestMethod: req.method,
      requestUrl: req.originalUrl,
    });
  }
  recordServerSyncOperation({
    profileId: activeProfileId,
    entityType: "recommendation",
    entityId: recId,
    action: "delete",
    payload: {
      id: recId,
      profileId: activeProfileId,
      updatedAt: Date.now(),
    },
    requestMethod: req.method,
    requestUrl: req.originalUrl,
  });

  res.json({ success: true, showId: newShowId });
});

export default router;

function selectRecommendationForSync(id: string, profileId: string): RecommendationRow | null {
  return (
    (db
      .prepare("SELECT * FROM recommendations WHERE id = ? AND profileId = ?")
      .get(id, profileId) as RecommendationRow | undefined) ?? null
  );
}

function recommendationSyncPayload(row: RecommendationRow): Record<string, unknown> {
  return recommendationPayload(row);
}

function parseJsonColumn(value: string | null): any {
  if (!value) return null;
  try {
    return JSON.parse(value);
  } catch {
    return value;
  }
}
