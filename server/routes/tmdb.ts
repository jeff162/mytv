/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Direct TMDB lookups exposed to the frontend for picker UIs:
// - search suggestions (typeahead), TV and movies
// - show details (year, rating, season list), TV only
// - season details (episode list), TV only
//
// These are stateless — they don't read or write the local database.

import { apiRouter } from "../apiRouter";
import { authMiddleware } from "../auth";
import {
  fetchBasicShowDetails,
  fetchSeasonDetails,
  readSearchSuggestions,
  searchTitles,
  tmdbApiKey,
} from "../services/tmdb";

const router = apiRouter();

// Search suggestions: TV and movies, as TMDB ranks them.
router.get("/api/tmdb/search", authMiddleware, async (req, res) => {
  const query = req.query.q as string;
  if (!tmdbApiKey() || !query) return res.status(400).json({ error: "Invalid search" });

  try {
    const data = await searchTitles(query);
    if (!data) throw new Error("TMDB Search Failed");
    res.json({ results: readSearchSuggestions(data) });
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

// A TMDB id from the path, or null when it is not one. The ids go into the
// path of a request to TMDB, so anything else could reach another TMDB
// endpoint with the household's key. Season 0 holds the specials.
function readTmdbNumber(value: string, min: 0 | 1): number | null {
  if (!/^\d+$/.test(value)) return null;
  const number = Number(value);
  return Number.isSafeInteger(number) && number >= min ? number : null;
}

// Get Season details (episodes)
router.get("/api/tmdb/show/:id/season/:season", authMiddleware, async (req, res) => {
  if (!tmdbApiKey()) return res.status(400).json({ error: "TMDB not configured" });
  const tmdbId = readTmdbNumber(req.params.id, 1);
  const season = readTmdbNumber(req.params.season, 0);
  if (tmdbId === null || season === null) return res.status(400).json({ error: "Invalid season" });

  try {
    const data = await fetchSeasonDetails(tmdbId, season);
    if (!data) return res.status(404).json({ error: "Season details not found on TMDB" });

    res.json({
      episodes:
        data.episodes?.map((e: any) => ({
          id: e.id,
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
  const tmdbId = readTmdbNumber(req.params.id, 1);
  if (tmdbId === null) return res.status(400).json({ error: "Invalid title" });

  try {
    // The season list only: episodes come from the season route.
    const details = await fetchBasicShowDetails(tmdbId);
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
