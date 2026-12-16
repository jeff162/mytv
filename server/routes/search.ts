/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// `/api/search` is the "user just typed a title" lookup: the first TV or
// movie result TMDB ranks for it. Without a TMDB key it answers 400, and
// the Add Show dialog goes to manual entry. Callers branch on `mediaType`:
// a TV result carries a season list and episode dates, a movie does not.

import type { Response } from "express";
import { apiRouter } from "../apiRouter";
import { authMiddleware } from "../auth";
import {
  fetchTitleDetailsWithProviders,
  readSearchSuggestions,
  searchTitles,
  tmdbApiKey,
  TMDB_IMAGE_BASE,
} from "../services/tmdb";
import { readPosterUrl } from "../../src/lib/posterUrl";
import { readMediaType, type MediaType } from "../../src/lib/titleIdentity";

const router = apiRouter();

router.post("/api/search", authMiddleware, async (req, res) => {
  const { title } = req.body;

  if (!tmdbApiKey()) return res.status(400).json({ error: "TMDB not configured" });

  try {
    const searchData = await searchTitles(title);
    const first = readSearchSuggestions(searchData)[0];
    if (!first) return res.status(404).json({ error: "Show not found" });
    await sendSearchResult(res, first.mediaType, first.tmdbId);
  } catch (error) {
    console.error("TMDB Error:", error);
    res.status(500).json({ error: "Failed to fetch show details via TMDB" });
  }
});

// The same answer as `/api/search` for a suggestion the user picked, so
// the title they chose is the one opened. Searching its name again could
// open a different title: a series and its film share a name.
router.get("/api/search/:mediaType/:tmdbId", authMiddleware, async (req, res) => {
  if (!tmdbApiKey()) return res.status(400).json({ error: "TMDB not configured" });
  const mediaType = readMediaType(req.params.mediaType);
  const tmdbId = Number(req.params.tmdbId);
  if (!mediaType || !Number.isInteger(tmdbId) || tmdbId <= 0) {
    return res.status(400).json({ error: "Invalid title" });
  }
  try {
    await sendSearchResult(res, mediaType, tmdbId);
  } catch (error) {
    console.error("TMDB Error:", error);
    res.status(500).json({ error: "Failed to fetch show details via TMDB" });
  }
});

async function sendSearchResult(res: Response, mediaType: MediaType, tmdbId: number) {
  const details = await fetchTitleDetailsWithProviders(mediaType, tmdbId);
  if (!details) {
    res.status(500).json({ error: "Failed to fetch show details via TMDB" });
    return;
  }
  const posterUrl = details.poster_path ? `${TMDB_IMAGE_BASE}/w500${details.poster_path}` : "";

  if (mediaType === "movie") {
    res.json({
      mediaType,
      title: details.title,
      tmdbId: details.id,
      posterUrl,
      tmdbData: details,
      description: details.overview,
    });
    return;
  }

  res.json({
    mediaType,
    title: details.name,
    tmdbId: details.id,
    service: details.service || "Unknown",
    posterUrl,
    nextEpisodeReleaseDate: details.next_episode_to_air?.air_date ?? null,
    lastAiredDate: details.last_episode_to_air?.air_date ?? null,
    totalSeasons: details.number_of_seasons,
    totalEpisodes: details.number_of_episodes,
    tmdbData: details,
    description: details.overview,
    seasons:
      details.seasons?.map((s: any) => ({
        seasonNumber: s.season_number,
        episodeCount: s.episode_count,
        name: s.name,
        airDate: s.air_date,
      })) || [],
  });
}

export default router;
