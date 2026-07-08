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
import type { RecommendationRow } from "../db/types";
import { buildUpdateClause, RECOMMENDATION_UPDATABLE_COLUMNS } from "../updateClause";

const router = Router();

router.get("/api/recommendations", authMiddleware, (req: AuthedRequest, res) => {
  const recs = db.prepare("SELECT * FROM recommendations WHERE profileId = ? ORDER BY createdAt DESC").all(req.profileId);
  res.json(recs);
});

router.post("/api/recommendations", authMiddleware, (req: AuthedRequest, res) => {
  const { id: requestedId, title, recommender, notes, service, tmdbId, posterUrl } = req.body;
  const id = typeof requestedId === 'string' && requestedId ? requestedId : crypto.randomUUID();
  const stmt = db.prepare(`
    INSERT INTO recommendations (id, userId, profileId, title, recommender, notes, service, tmdbId, posterUrl)
    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
  `);
  stmt.run(id, req.accountId, req.profileId, title, recommender, notes, service, tmdbId || null, posterUrl || null);
  res.json({ id, ...req.body });
});

router.patch("/api/recommendations/:id", authMiddleware, (req: AuthedRequest, res) => {
  const payload = req.body as Record<string, unknown>;
  if (payload.title !== undefined && (typeof payload.title !== 'string' || !payload.title.trim())) {
    return res.status(400).json({ error: "title must be a non-empty string when provided" });
  }

  const updates: Record<string, unknown> = { updatedAt: new Date().toISOString() };
  if (payload.title !== undefined) {
    updates.title = typeof payload.title === 'string' ? payload.title.trim() : payload.title;
  }
  if (payload.recommender !== undefined) updates.recommender = payload.recommender;
  if (payload.notes !== undefined) updates.notes = payload.notes;
  if (payload.service !== undefined) updates.service = payload.service;
  if (payload.tmdbId !== undefined) updates.tmdbId = payload.tmdbId;
  if (payload.posterUrl !== undefined) updates.posterUrl = payload.posterUrl;

  const built = buildUpdateClause(RECOMMENDATION_UPDATABLE_COLUMNS, updates);
  if (!built) {
    return res.json({ success: true, status: "no updates" });
  }

  const stmt = db.prepare(`UPDATE recommendations SET ${built.setClause}, updatedAt = CURRENT_TIMESTAMP WHERE id = ? AND profileId = ?`);
  const result = stmt.run(...built.values, req.params.id, req.profileId);
  if (result.changes === 0) {
    return res.status(404).json({ error: "Recommendation not found" });
  }
  res.json({ success: true });
});

router.delete("/api/recommendations/:id", authMiddleware, (req: AuthedRequest, res) => {
  const rec: any = db.prepare("SELECT posterUrl FROM recommendations WHERE id = ?").get(req.params.id);
  db.prepare("DELETE FROM recommendations WHERE id = ? AND profileId = ?").run(req.params.id, req.profileId);
  if (rec && rec.posterUrl) {
    cleanupCachedImage(rec.posterUrl);
  }
  res.json({ success: true });
});

// Promote a recommendation to a real show. Looks up TMDB metadata
// for the row if a tmdbId is set, copies into shows, attributes
// the recommender in the show's `comments`, and removes the rec.
router.post("/api/recommendations/:id/accept", authMiddleware, async (req: AuthedRequest, res) => {
  const recId = req.params.id;
  const rec = db.prepare("SELECT * FROM recommendations WHERE id = ? AND profileId = ?").get(recId, req.profileId) as RecommendationRow | undefined;
  if (!rec) return res.status(404).json({ error: "Recommendation not found" });

  let tmdbDataStr = null;
  let nextEpisodeDate = null;
  let lastAiredDate = null;
  let totalSeasons = null;
  let totalEpisodes = null;

  if (rec.tmdbId) {
    const details = await fetchShowDetails(rec.tmdbId);
    if (details) {
      tmdbDataStr = JSON.stringify(details);
      nextEpisodeDate = details.next_episode_to_air ? details.next_episode_to_air.air_date : null;
      lastAiredDate = details.last_episode_to_air ? details.last_episode_to_air.air_date : null;
      totalSeasons = details.number_of_seasons;
      totalEpisodes = details.number_of_episodes;
    }
  }

  const newShowId = crypto.randomUUID();
  db.prepare(`
    INSERT INTO shows (id, userId, profileId, title, service, tmdbId, currentSeason, currentEpisode, status, posterUrl, tmdbData, nextEpisodeReleaseDate, lastAiredDate, totalSeasons, totalEpisodes)
    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
  `).run(
    newShowId, req.accountId, req.profileId, rec.title, rec.service, rec.tmdbId || null,
    1, 0, 'watching', rec.posterUrl || null, tmdbDataStr,
    nextEpisodeDate, lastAiredDate, totalSeasons, totalEpisodes,
  );

  if (rec.recommender) {
    const notesStr = rec.notes ? `\n\n"${rec.notes}"` : '';
    const comments = `Recommended by ${rec.recommender}${notesStr}`;
    db.prepare("UPDATE shows SET comments = ? WHERE id = ?").run(comments, newShowId);
  }

  // Auto-add the show's service to the user's sources list (mirrors
  // the client-side auto-add in AddShowModal). Without this, a show
  // accepted from a friend's recommendation lands with a `service`
  // value that doesn't correspond to any row in `sources`, so the
  // sources page can't surface it and the alias/carrier resolution
  // has nothing to resolve. Skip the "no information" sentinels.
  const serviceName = (rec.service || '').trim();
  const isSentinel = !serviceName ||
    serviceName.toLowerCase() === 'other' ||
    serviceName.toLowerCase() === 'unknown';
  if (!isSentinel) {
    const sourceScopeId = getSourceScopeId(req.accountId, req.profileId);
    const exists = db
      .prepare("SELECT id FROM sources WHERE profileId = ? AND LOWER(name) = LOWER(?)")
      .get(sourceScopeId, serviceName);
    if (!exists) {
      db.prepare(
        "INSERT INTO sources (id, userId, profileId, name, type, isActive) VALUES (?, ?, ?, ?, ?, ?)",
      ).run(crypto.randomUUID(), req.accountId, sourceScopeId, serviceName, 'streaming', 1);
    }
  }

  db.prepare("DELETE FROM recommendations WHERE id = ?").run(recId);

  res.json({ success: true, showId: newShowId });
});

export default router;
