/*
 * SPDX-License-Identifier: MIT
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import { Router } from "express";
import crypto from "crypto";
import { db } from "../db";
import { authMiddleware, type AuthedRequest } from "../auth";
import { buildUpdateClause, SHOW_UPDATABLE_COLUMNS } from "../updateClause";
import { cleanupCachedImage } from "../imageCache";
import { fetchShowDetails, tmdbApiKey, tmdbPosterProxyUrl } from "../services/tmdb";
import type { ShowRow } from "../db/types";

const router = Router();

// Re-fetch TMDB metadata for every show in the active profile.
// Iterates serially — TMDB rate-limits aggressively, and serial
// requests keep us under their per-second cap without bookkeeping.
router.post("/api/shows/refresh", authMiddleware, async (req: AuthedRequest, res) => {
  if (!tmdbApiKey()) return res.status(400).json({ error: "TMDB API Key not configured" });

  const shows = db.prepare("SELECT id, tmdbId, title FROM shows WHERE profileId = ? AND tmdbId IS NOT NULL").all(req.profileId) as Pick<ShowRow, 'id' | 'tmdbId' | 'title'>[];

  let updatedCount = 0;
  for (const show of shows) {
    if (show.tmdbId == null) continue; // SQL filter already handles this; the guard narrows TS.
    try {
      const details = await fetchShowDetails(show.tmdbId);
      if (!details) continue;

      const nextEpisodeDate = details.next_episode_to_air ? details.next_episode_to_air.air_date : null;
      const lastAiredDate = details.last_episode_to_air ? details.last_episode_to_air.air_date : null;
      const posterUrl = tmdbPosterProxyUrl(details.poster_path);
      const service = details.networks && details.networks.length > 0 ? details.networks[0].name : null;

      const detailsWithSuggestion = { ...details, service };

      const updateStmt = db.prepare(`
        UPDATE shows
        SET
          nextEpisodeReleaseDate = COALESCE(?, nextEpisodeReleaseDate),
          lastAiredDate = COALESCE(?, lastAiredDate),
          totalSeasons = COALESCE(?, totalSeasons),
          totalEpisodes = COALESCE(?, totalEpisodes),
          tmdbData = COALESCE(?, tmdbData),
          posterUrl = COALESCE(?, posterUrl),
          service = COALESCE(?, service),
          updatedAt = CURRENT_TIMESTAMP
        WHERE id = ?
      `);
      updateStmt.run(nextEpisodeDate, lastAiredDate, details.number_of_seasons, details.number_of_episodes, JSON.stringify(detailsWithSuggestion), posterUrl, service, show.id);
      updatedCount++;
    } catch (e) {
      console.error(`Failed to refresh show ${show.title}:`, e);
    }
  }

  res.json({ success: true, updatedCount });
});

router.get("/api/shows", authMiddleware, (req: AuthedRequest, res) => {
  const shows = db.prepare("SELECT * FROM shows WHERE profileId = ? ORDER BY updatedAt DESC").all(req.profileId);
  res.json(shows);
});

router.post("/api/shows", authMiddleware, (req: AuthedRequest, res) => {
  const { title, service, tmdbId, currentSeason, currentEpisode, status, posterUrl, nextEpisodeReleaseDate, lastAiredDate, totalSeasons, totalEpisodes, tmdbData, isArchived, lastAcknowledgedEpisode, rating, comments } = req.body;
  const id = crypto.randomUUID();
  const posterProxy = (posterUrl && !posterUrl.includes('/api/image-proxy'))
    ? `/api/image-proxy?url=${encodeURIComponent(posterUrl)}`
    : (posterUrl || '');

  const stmt = db.prepare(`
    INSERT INTO shows (id, userId, profileId, title, service, tmdbId, currentSeason, currentEpisode, status, posterUrl, nextEpisodeReleaseDate, lastAiredDate, totalSeasons, totalEpisodes, tmdbData, isArchived, lastAcknowledgedEpisode, rating, comments)
    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
  `);
  stmt.run(id, req.accountId, req.profileId, title, service, tmdbId, currentSeason, currentEpisode, status, posterProxy, nextEpisodeReleaseDate, lastAiredDate || null, totalSeasons || null, totalEpisodes || null, tmdbData ? JSON.stringify(tmdbData) : null, isArchived ? 1 : 0, lastAcknowledgedEpisode || null, rating || null, comments || null);
  res.json({ id, ...req.body, posterUrl: posterProxy });
});

router.patch("/api/shows/:id", authMiddleware, (req: AuthedRequest, res) => {
  const { id } = req.params;
  const updates = req.body;

  // If updating progress OR archiving, also update lastWatchedAt
  if (updates.currentEpisode !== undefined || updates.currentSeason !== undefined || updates.isArchived === 1) {
    if (!updates.lastWatchedAt) {
      updates.lastWatchedAt = new Date().toISOString();
    }
  }

  const built = buildUpdateClause(SHOW_UPDATABLE_COLUMNS, updates);
  if (!built) return res.json({ success: true, status: "no updates" });
  const stmt = db.prepare(`UPDATE shows SET ${built.setClause}, updatedAt = CURRENT_TIMESTAMP WHERE id = ? AND profileId = ?`);
  stmt.run(...built.values, id, req.profileId);
  res.json({ success: true });
});

router.delete("/api/shows/:id", authMiddleware, (req: AuthedRequest, res) => {
  const show: any = db.prepare("SELECT posterUrl FROM shows WHERE id = ?").get(req.params.id);
  db.prepare("DELETE FROM shows WHERE id = ? AND profileId = ?").run(req.params.id, req.profileId);

  if (show && show.posterUrl) {
    cleanupCachedImage(show.posterUrl);
  }

  res.json({ success: true });
});

export default router;
