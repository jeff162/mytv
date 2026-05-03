/*
 * SPDX-License-Identifier: MIT
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// `/api/search` is the "user just typed a show name" lookup. It
// resolves to TMDB when a key is configured and falls back to the
// Gemini AI when not. The two paths return slightly different
// shapes — TMDB carries the full `tmdbData` blob and a season
// list; Gemini returns a minimal stub. Callers branch on the
// returned `source` field.

import { Router } from "express";
import { Type } from "@google/genai";
import { ai } from "../ai";
import { authMiddleware } from "../auth";
import { searchShows, fetchShowDetails, tmdbApiKey, tmdbPosterProxyUrl, TMDB_IMAGE_BASE } from "../services/tmdb";

const router = Router();

router.post("/api/search", authMiddleware, async (req, res) => {
  const { title } = req.body;

  if (!tmdbApiKey()) {
    // Fallback to Gemini if TMDB is not configured
    try {
      const response = await ai.models.generateContent({
        model: "gemini-3-flash-preview",
        contents: `Find details for the TV show "${title}". Provide its official title, primary streaming service, a reliable poster image URL (from a CDN like TMDB or similar), and the release date of the next episode if it is currently airing or has an upcoming season announced. If not known, leave that field empty.`,
        config: {
          responseMimeType: "application/json",
          responseSchema: {
            type: Type.OBJECT,
            properties: {
              title: { type: Type.STRING },
              service: { type: Type.STRING },
              posterUrl: { type: Type.STRING },
              nextEpisodeReleaseDate: { type: Type.STRING },
              description: { type: Type.STRING },
            },
            required: ["title"],
          },
        },
      });
      return res.json({ ...JSON.parse(response.text!), source: 'ai' });
    } catch (error) {
      console.error(error);
      return res.status(500).json({ error: "Failed to fetch show details via AI" });
    }
  }

  try {
    const searchData = await searchShows(title);
    if (!searchData?.results || searchData.results.length === 0) {
      return res.status(404).json({ error: "Show not found" });
    }

    const show = searchData.results[0];
    const details = await fetchShowDetails(show.id);
    if (!details) return res.status(500).json({ error: "Failed to fetch show details via TMDB" });

    const service = details.networks && details.networks.length > 0 ? details.networks[0].name : 'Unknown';

    // Inject the suggested service into the details object so it persists in tmdbData
    const detailsWithSuggestion = { ...details, service };

    const nextEpisodeDate = details.next_episode_to_air ? details.next_episode_to_air.air_date : null;
    const lastAiredDate = details.last_episode_to_air ? details.last_episode_to_air.air_date : null;

    res.json({
      title: details.name,
      tmdbId: details.id,
      service,
      posterUrl: details.poster_path ? `${TMDB_IMAGE_BASE}/w500${details.poster_path}` : '',
      nextEpisodeReleaseDate: nextEpisodeDate,
      lastAiredDate,
      totalSeasons: details.number_of_seasons,
      totalEpisodes: details.number_of_episodes,
      tmdbData: detailsWithSuggestion,
      description: details.overview,
      seasons: details.seasons?.map((s: any) => ({
        seasonNumber: s.season_number,
        episodeCount: s.episode_count,
        name: s.name,
        airDate: s.air_date,
      })) || [],
      source: 'tmdb',
    });
  } catch (error) {
    console.error("TMDB Error:", error);
    res.status(500).json({ error: "Failed to fetch show details via TMDB" });
  }
});

export default router;
