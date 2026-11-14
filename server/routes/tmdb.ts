/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Direct TMDB lookups exposed to the frontend for picker UIs:
// - search suggestions (typeahead)
// - show details (year, rating, season list)
// - season details (episode list)
//
// These are stateless — they don't read or write the local database.

import { Router } from "express";
import { authMiddleware } from "../auth";
import { searchShows, fetchShowDetails, fetchSeasonDetails, tmdbApiKey } from "../services/tmdb";

const router = Router();

// Search for multiple shows (suggestions)
router.get("/api/tmdb/search", authMiddleware, async (req, res) => {
  const query = req.query.q as string;
  if (!tmdbApiKey() || !query) return res.status(400).json({ error: "Invalid search" });

  try {
    const data = await searchShows(query);
    if (!data) throw new Error("TMDB Search Failed");

    const results =
      data.results?.slice(0, 20).map((s: any) => ({
        tmdbId: s.id,
        title: s.name,
        year: s.first_air_date ? s.first_air_date.split("-")[0] : "N/A",
        posterUrl: s.poster_path ? `https://image.tmdb.org/t/p/w92${s.poster_path}` : null,
      })) || [];

    res.json({ results });
  } catch (error) {
    console.error(error);
    res.status(500).json({ error: "Failed to fetch suggestions" });
  }
});

router.get("/api/tmdb/client-key", authMiddleware, (_req, res) => {
  if (process.env.PROVIDE_TMDB_KEY_TO_CLIENTS !== "true") {
    return res.status(403).json({ error: "TMDB key provisioning is disabled" });
  }

  const key = tmdbApiKey();
  if (!key) {
    return res.status(404).json({ error: "TMDB key is not configured" });
  }

  res.json({ tmdbApiKey: key });
});

// Get Season details (episodes)
router.get("/api/tmdb/show/:id/season/:season", authMiddleware, async (req, res) => {
  if (!tmdbApiKey()) return res.status(400).json({ error: "TMDB not configured" });

  try {
    const data = await fetchSeasonDetails(req.params.id, req.params.season);
    if (!data) return res.status(404).json({ error: "Season details not found on TMDB" });

    res.json({
      episodes:
        data.episodes?.map((e: any) => ({
          episodeNumber: e.episode_number,
          name: e.name || `Episode ${e.episode_number}`,
          airDate: e.air_date,
        })) || [],
    });
  } catch (error) {
    console.error("Internal TMDB Error:", error);
    res.status(500).json({ error: "Failed to fetch season details" });
  }
});

router.get("/api/tmdb/show/:id", authMiddleware, async (req, res) => {
  if (!tmdbApiKey()) return res.status(400).json({ error: "TMDB not configured" });

  try {
    const details = await fetchShowDetails(req.params.id);
    if (!details) throw new Error("TMDB Fetch Failed");

    res.json({
      title: details.name,
      tmdbId: details.id,
      year: details.first_air_date ? details.first_air_date.split("-")[0] : "Unknown",
      rating: details.vote_average ? Math.round(details.vote_average * 10) : null,
      seasonsCount: details.number_of_seasons,
      seasons:
        details.seasons?.map((s: any) => ({
          seasonNumber: s.season_number,
          episodeCount: s.episode_count,
          name: s.name,
          airDate: s.air_date,
        })) || [],
    });
  } catch (error) {
    console.error(error);
    res.status(500).json({ error: "Failed to fetch show details" });
  }
});

export default router;
