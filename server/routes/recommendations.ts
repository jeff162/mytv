/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import { Router } from "express";
import crypto from "crypto";
import { db } from "../db";
import { authMiddleware, type AuthedRequest } from "../auth";
import { cleanupCachedImage } from "../imageCache";
import { fetchShowDetails } from "../services/tmdb";
import { getSourceScopeId } from "../sourceScope";
import type { RecommendationRow, ShowRow, SourceRow } from "../db/types";
import { buildUpdateClause, RECOMMENDATION_UPDATABLE_COLUMNS } from "../updateClause";
import { recordServerSyncOperation } from "../services/syncLog";
import { recommendersOf, recordRecommender } from "../services/recommenders";
import { listRecommendations } from "../services/profileSnapshot";
import { editedFields, recordFieldEdits } from "../services/fieldEdits";
import {
  fillRecommendationDetails,
  recommendationPayload,
} from "../services/recommendationDetails";
import { readMediaType } from "../../src/lib/titleIdentity";

const router = Router();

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
  // Movie details come from TMDB's movie endpoints, which this does not
  // ask yet.
  if (rec.mediaType !== "tv") {
    return res.status(400).json({ error: "Only TV recommendations have details yet" });
  }
  const tmdbData = await fillRecommendationDetails(rec.id, activeProfileId, rec.tmdbId);
  if (!tmdbData) return res.status(502).json({ error: "TMDB details unavailable" });
  res.json({ tmdbData });
});

router.post("/api/recommendations", authMiddleware, (req: AuthedRequest, res) => {
  const accountId = req.accountId || "local";
  const activeProfileId = req.profileId || "default";
  // Who recommended it is saved through PUT /api/recommenders.
  const { id: requestedId, title, notes, service, tmdbId, posterUrl } = req.body;
  const mediaType = readMediaType(req.body.mediaType);
  if (!mediaType) return res.status(400).json({ error: "mediaType must be tv or movie" });
  const id = typeof requestedId === "string" && requestedId ? requestedId : crypto.randomUUID();
  const stmt = db.prepare(`
    INSERT INTO recommendations (id, userId, profileId, title, notes, service, mediaType, tmdbId, posterUrl)
    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
  `);
  stmt.run(
    id,
    accountId,
    activeProfileId,
    title,
    notes,
    service,
    mediaType,
    tmdbId || null,
    posterUrl || null,
  );
  const row = selectRecommendationForSync(id, activeProfileId);
  if (row) {
    recordServerSyncOperation({
      accountId,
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
  const accountId = req.accountId || "local";
  const activeProfileId = req.profileId || "default";
  const payload = req.body as Record<string, unknown>;
  if (payload.title !== undefined && (typeof payload.title !== "string" || !payload.title.trim())) {
    return res.status(400).json({ error: "title must be a non-empty string when provided" });
  }

  const updates: Record<string, unknown> = { updatedAt: Date.now() };
  if (payload.title !== undefined) {
    updates.title = typeof payload.title === "string" ? payload.title.trim() : payload.title;
  }
  if (payload.notes !== undefined) updates.notes = payload.notes;
  if (payload.service !== undefined) updates.service = payload.service;
  if (payload.tmdbId !== undefined) updates.tmdbId = payload.tmdbId;
  if (payload.posterUrl !== undefined) updates.posterUrl = payload.posterUrl;

  const built = buildUpdateClause(RECOMMENDATION_UPDATABLE_COLUMNS, updates);
  if (!built) {
    return res.json({ success: true, status: "no updates" });
  }

  const stmt = db.prepare(
    `UPDATE recommendations SET ${built.setClause}, updatedAt = ? WHERE id = ? AND profileId = ?`,
  );
  const editedAt = Date.now();
  const result = stmt.run(...built.values, editedAt, req.params.id, activeProfileId);
  if (result.changes === 0) {
    return res.status(404).json({ error: "Recommendation not found" });
  }
  recordFieldEdits(
    activeProfileId,
    "recommendation",
    req.params.id,
    editedFields(updates, RECOMMENDATION_UPDATABLE_COLUMNS),
    editedAt,
  );
  const row = selectRecommendationForSync(req.params.id, activeProfileId);
  if (row) {
    recordServerSyncOperation({
      accountId,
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
  const accountId = req.accountId || "local";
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
      accountId,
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
router.post("/api/recommendations/:id/accept", authMiddleware, async (req: AuthedRequest, res) => {
  const accountId = req.accountId || "local";
  const activeProfileId = req.profileId || "default";
  const recId = req.params.id;
  const rec = db
    .prepare("SELECT * FROM recommendations WHERE id = ? AND profileId = ?")
    .get(recId, activeProfileId) as RecommendationRow | undefined;
  if (!rec) return res.status(404).json({ error: "Recommendation not found" });

  let tmdbDataStr = null;
  let nextEpisodeDate = null;
  let lastAiredDate = null;
  let totalSeasons = null;
  let totalEpisodes = null;

  if (rec.tmdbId) {
    // Fresh details have episode dates; the stored ones are the fallback
    // when TMDB can't be reached. A movie has only its stored ones until
    // movie details are fetched.
    const fresh = rec.mediaType === "tv" ? await fetchShowDetails(rec.tmdbId) : null;
    const details = fresh ?? parseJsonColumn(rec.tmdbData);
    if (details) {
      tmdbDataStr = JSON.stringify(details);
      nextEpisodeDate = details.next_episode_to_air ? details.next_episode_to_air.air_date : null;
      lastAiredDate = details.last_episode_to_air ? details.last_episode_to_air.air_date : null;
      totalSeasons = details.number_of_seasons;
      totalEpisodes = details.number_of_episodes;
    }
  }

  const newShowId = crypto.randomUUID();
  db.prepare(
    `
    INSERT INTO shows (id, userId, profileId, title, service, mediaType, tmdbId, currentSeason, currentEpisode, status, posterUrl, tmdbData, nextEpisodeReleaseDate, lastAiredDate, totalSeasons, totalEpisodes, comments)
    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
  `,
  ).run(
    newShowId,
    accountId,
    activeProfileId,
    rec.title,
    rec.service,
    rec.mediaType,
    rec.tmdbId || null,
    1,
    0,
    "watching",
    rec.posterUrl || null,
    tmdbDataStr,
    nextEpisodeDate,
    lastAiredDate,
    totalSeasons,
    totalEpisodes,
    rec.notes?.trim() ? rec.notes : null,
  );

  // Auto-add the show's service to the user's sources list (mirrors
  // the client-side auto-add in AddShowModal). Without this, a show
  // accepted from a friend's recommendation lands with a `service`
  // value that doesn't correspond to any row in `sources`, so the
  // sources page can't surface it and the alias/carrier resolution
  // has nothing to resolve. Skip the "no information" sentinels.
  const serviceName = (rec.service || "").trim();
  const isSentinel =
    !serviceName ||
    serviceName.toLowerCase() === "other" ||
    serviceName.toLowerCase() === "unknown";
  if (!isSentinel) {
    const sourceScopeId = getSourceScopeId(accountId, activeProfileId);
    const exists = db
      .prepare("SELECT id FROM sources WHERE profileId = ? AND LOWER(name) = LOWER(?)")
      .get(sourceScopeId, serviceName);
    if (!exists) {
      const sourceId = crypto.randomUUID();
      db.prepare(
        "INSERT INTO sources (id, userId, profileId, name, type, isActive) VALUES (?, ?, ?, ?, ?, ?)",
      ).run(sourceId, accountId, sourceScopeId, serviceName, "streaming", 1);
      const source = db
        .prepare("SELECT * FROM sources WHERE id = ? AND profileId = ?")
        .get(sourceId, sourceScopeId) as SourceRow | undefined;
      if (source) {
        recordServerSyncOperation({
          accountId,
          profileId: activeProfileId,
          entityType: "source",
          entityId: sourceId,
          action: "create",
          payload: { ...source, isActive: source.isActive === 1 },
          createdAt: source.updatedAt,
          requestMethod: req.method,
          requestUrl: req.originalUrl,
        });
      }
    }
  }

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
      accountId,
      profileId: activeProfileId,
      entityType: "show",
      entityId: newShowId,
      action: "create",
      payload: {
        ...show,
        isArchived: show.isArchived === 1,
        tmdbData: parseJsonColumn(show.tmdbData),
      },
      createdAt: show.updatedAt,
      requestMethod: req.method,
      requestUrl: req.originalUrl,
    });
  }
  // The show keeps who recommended it, logged after the show's create so
  // a device pulls the show first.
  for (const recommender of recommenders) {
    recordRecommender({
      accountId,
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
    accountId,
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
