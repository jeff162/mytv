/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import React, { useState, useEffect } from "react";
import { api } from "../lib/api";
import { useLibrary, type AnnotatedShow } from "../lib/LibraryContext";
import { statusAfterProgress } from "../lib/showStatus";
import type { ShowUpdate } from "../lib/types";
import { X, Loader2, Save } from "lucide-react";
import { motion } from "motion/react";
import {
  cn,
  hasAiredByDate,
  hasAiredSeasonData,
  hasNewContent,
  getLatestEpisodeFromData,
  parseTmdbData,
  sortSeasonsByAirDate,
} from "../lib/utils";
import { getDisplaySourceName, suggestServices } from "../lib/sourceGraph";
import ServicePicker from "./ServicePicker";

interface UpdateProgressModalProps {
  show: AnnotatedShow;
  isOpen: boolean;
  onClose: () => void;
  // Optional callback for components that want a hook after a save
  // (e.g., to clear UI state). Library state propagation no longer
  // needs it — handled by LibraryContext's optimistic updateShow.
  onSuccess?: () => void;
}

export default function UpdateProgressModal({
  show,
  isOpen,
  onClose,
  onSuccess,
}: UpdateProgressModalProps) {
  const { sources, updateShow, addSource } = useLibrary();
  const initialHasNew = show ? hasNewContent(show) : null;

  let initialSeason = show.currentSeason ?? 1;
  let initialEpisode = show.currentEpisode ?? 0;

  if (!show.isArchived && initialHasNew) {
    const data = parseTmdbData(show.tmdbData);
    const currentSeasonData = data?.seasons?.find((s) => s.season_number === initialSeason);
    if (currentSeasonData && initialEpisode >= (currentSeasonData.episode_count ?? 0)) {
      // They finished this season, advance to next
      const nextSeasonData = data?.seasons?.find((s) => s.season_number === initialSeason + 1);
      if (nextSeasonData && (nextSeasonData.episode_count ?? 0) > 0) {
        initialSeason = initialSeason + 1;
        initialEpisode = 0;
      }
    }
  }

  const [season, setSeason] = useState(initialSeason);
  const [episode, setEpisode] = useState(initialEpisode);
  // Said by the user, until they pick another position.
  const [caughtUp, setCaughtUp] = useState(false);
  const [service, setService] = useState(show.service ?? "");
  const [episodes, setEpisodes] = useState<any[]>([]);
  const [seasons, setSeasons] = useState<any[]>([]);
  const [loading, setLoading] = useState(false);
  const [loadingEpisodes, setLoadingEpisodes] = useState(false);
  const [saving, setSaving] = useState(false);

  // Fetch full show details from TMDB to get season list if we don't have it
  useEffect(() => {
    if (isOpen && show.tmdbId) {
      const fetchShowDetails = async () => {
        setLoading(true);
        try {
          const result = await api.getShowDetails(show.tmdbId!);
          setSeasons(result.seasons || []);
        } catch (error) {
          console.error("Failed to fetch show details", error);
        } finally {
          setLoading(false);
        }
      };
      fetchShowDetails();
    }
  }, [isOpen, show.tmdbId]);

  // Fetch episodes when season changes
  useEffect(() => {
    if (isOpen && show.tmdbId && season !== undefined && season !== null) {
      const fetchEpisodes = async () => {
        setLoadingEpisodes(true);
        try {
          const data = await api.getSeasonDetails(show.tmdbId!, season);
          setEpisodes(data.episodes || []);
        } catch (error) {
          console.error("Failed to fetch episodes", error);
          setEpisodes([]);
        } finally {
          setLoadingEpisodes(false);
        }
      };
      fetchEpisodes();
    }
  }, [isOpen, show.tmdbId, season]);

  const handleSave = async () => {
    setSaving(true);
    try {
      // Auto-add new source if it doesn't exist. Reads from
      // context's sources list — no per-save fetch needed.
      const exists = sources.some((s) => s.name.toLowerCase() === service.toLowerCase());
      if (!exists && service && service !== "Other" && service !== "Unknown") {
        await addSource({ name: service, type: "streaming", isActive: 1 });
      }

      const latest = getLatestEpisodeFromData(show.tmdbData);
      const atOrPastLatest =
        !!latest &&
        (season > latest.season || (season === latest.season && episode >= latest.episode));

      const updatePayload: ShowUpdate = {
        currentSeason: season,
        currentEpisode: episode,
        status: statusAfterProgress({
          status: show.status,
          isArchived: !!show.isArchived,
          moved: season !== (show.currentSeason ?? 1) || episode !== (show.currentEpisode ?? 0),
          caughtUp,
          hasAired: hasAiredSeasonData(show),
        }),
        service: service,
      };

      if (atOrPastLatest) {
        updatePayload.lastAcknowledgedEpisode = `S${latest.season}E${latest.episode}`;
      }

      await updateShow(show.id, updatePayload);
      onSuccess?.();
      onClose();
    } catch (error) {
      console.error(error);
    } finally {
      setSaving(false);
    }
  };

  if (!isOpen) return null;

  return (
    <div className="fixed inset-0 z-[70] flex items-end sm:items-center justify-center p-4 pb-24 sm:pb-4 bg-black/60 backdrop-blur-sm">
      <motion.div
        initial={{ y: "100%", opacity: 0 }}
        animate={{ y: 0, opacity: 1 }}
        exit={{ y: "100%", opacity: 0 }}
        className="w-full max-w-md bg-white dark:bg-zinc-900 rounded-3xl shadow-2xl border border-zinc-200 dark:border-zinc-800"
      >
        <div className="p-6">
          <div className="flex justify-between items-center mb-6">
            <div>
              <h2 className="text-xl font-bold text-zinc-900 dark:text-zinc-100 uppercase tracking-tight">
                Update Show
              </h2>
              <p className="text-xs text-zinc-500 font-bold mt-0.5 opacity-60 truncate max-w-[200px]">
                {show.title}
              </p>
            </div>
            <button
              onClick={onClose}
              className="p-2 text-zinc-400 hover:text-zinc-600 transition-colors"
            >
              <X size={24} />
            </button>
          </div>

          <div className="space-y-6">
            <div className="space-y-1.5">
              <label className="text-[10px] uppercase font-bold text-zinc-400 px-1">
                Your Progress
              </label>
              <button
                onClick={() => {
                  let lastSeasonNum = season;
                  let lastEpisodeNum = episode;

                  if (show.tmdbData) {
                    const latest = getLatestEpisodeFromData(show.tmdbData);
                    if (latest) {
                      lastSeasonNum = latest.season;
                      lastEpisodeNum = latest.episode;
                    }
                  } else if (seasons.length > 0) {
                    const airedSeasons = seasons.filter((s) => {
                      if (s.seasonNumber === 0) return false;
                      if (!s.airDate) return true;
                      return hasAiredByDate(s.airDate);
                    });
                    if (airedSeasons.length > 0) {
                      const lastSeason = airedSeasons[airedSeasons.length - 1];
                      lastSeasonNum = lastSeason.seasonNumber;
                      lastEpisodeNum = lastSeason.episodeCount || 0;
                    }
                  }

                  setCaughtUp(true);
                  setSeason(lastSeasonNum);
                  setEpisode(lastEpisodeNum);
                }}
                aria-pressed={caughtUp}
                className={cn(
                  "w-full py-3 rounded-2xl text-sm font-extrabold transition-all",
                  caughtUp
                    ? "bg-green-50 dark:bg-green-900/20 text-green-700 dark:text-green-400"
                    : "bg-zinc-100 dark:bg-zinc-800 text-zinc-600 dark:text-zinc-300 hover:bg-zinc-200 dark:hover:bg-zinc-700",
                )}
              >
                {caughtUp ? "Caught up with what has aired" : "I'm Caught Up"}
              </button>
            </div>

            <motion.div
              key="watching-fields"
              initial={{ opacity: 0, height: 0 }}
              animate={{ opacity: 1, height: "auto" }}
              exit={{ opacity: 0, height: 0 }}
              className="grid grid-cols-2 gap-4 overflow-hidden"
            >
              <div className="space-y-1.5">
                <label
                  htmlFor="update-progress-season"
                  className="text-[10px] uppercase font-bold text-zinc-400 px-1"
                >
                  Season
                </label>
                {show.tmdbId && seasons.length > 0 ? (
                  <select
                    id="update-progress-season"
                    name="update-progress-season"
                    disabled={loading}
                    className="w-full bg-zinc-50 dark:bg-zinc-800 border-2 border-zinc-100 dark:border-zinc-700 rounded-xl px-4 py-3 focus:border-indigo-500 outline-none font-bold appearance-none cursor-pointer disabled:opacity-50"
                    value={season}
                    onChange={(e) => {
                      setCaughtUp(false);
                      setSeason(parseInt(e.target.value));
                      setEpisode(0);
                    }}
                  >
                    {sortSeasonsByAirDate(seasons).map((s: any) => (
                      <option key={s.seasonNumber} value={s.seasonNumber}>
                        {s.name || `Season ${s.seasonNumber}`}
                        {s.airDate ? ` (${s.airDate.split("-")[0]})` : ""}
                      </option>
                    ))}
                  </select>
                ) : (
                  <input
                    id="update-progress-season"
                    name="update-progress-season"
                    type="number"
                    min="1"
                    className="w-full bg-zinc-50 dark:bg-zinc-800 border-2 border-zinc-100 dark:border-zinc-700 rounded-xl px-4 py-3 focus:border-indigo-500 outline-none font-bold text-center text-base sm:text-sm"
                    value={season || ""}
                    placeholder="Season #"
                    onChange={(e) => {
                      setCaughtUp(false);
                      setSeason(Math.max(1, parseInt(e.target.value) || 1));
                    }}
                  />
                )}
              </div>
              <div className="space-y-1.5">
                <label
                  htmlFor="update-progress-episode"
                  className="text-[10px] uppercase font-bold text-zinc-400 px-1"
                >
                  Last Episode
                </label>
                {show.tmdbId ? (
                  <div className="relative">
                    <select
                      id="update-progress-episode"
                      name="update-progress-episode"
                      disabled={loadingEpisodes}
                      className="w-full bg-zinc-50 dark:bg-zinc-800 border-2 border-zinc-100 dark:border-zinc-700 rounded-xl px-4 py-3 focus:border-indigo-500 outline-none font-bold appearance-none cursor-pointer disabled:opacity-50"
                      value={episode}
                      onChange={(e) => {
                        setCaughtUp(false);
                        setEpisode(parseInt(e.target.value));
                      }}
                    >
                      <option value={0}>{loadingEpisodes ? "..." : "No episodes watched"}</option>
                      {episodes.map((e: any) => {
                        const isFuture = e.airDate && !hasAiredByDate(e.airDate);
                        const isDefaultName = !e.name || /^Episode \d+$/i.test(e.name.trim());
                        const suffix = isFuture
                          ? ` — ${e.airDate}`
                          : isDefaultName
                            ? ""
                            : `: ${e.name}`;
                        return (
                          <option key={e.episodeNumber} value={e.episodeNumber}>
                            Ep {e.episodeNumber}
                            {suffix}
                          </option>
                        );
                      })}
                    </select>
                    <div className="absolute right-3 top-1/2 -translate-y-1/2 pointer-events-none">
                      {loadingEpisodes ? (
                        <Loader2 size={14} className="animate-spin text-indigo-500" />
                      ) : (
                        <div className="border-l-4 border-l-transparent border-r-4 border-r-transparent border-t-4 border-t-zinc-400" />
                      )}
                    </div>
                  </div>
                ) : (
                  <input
                    id="update-progress-episode"
                    name="update-progress-episode"
                    type="number"
                    min="0"
                    className="w-full bg-zinc-50 dark:bg-zinc-800 border-2 border-zinc-100 dark:border-zinc-700 rounded-xl px-4 py-3 focus:border-indigo-500 outline-none font-bold text-center text-base sm:text-sm"
                    value={episode || ""}
                    placeholder="No episodes watched"
                    onChange={(e) => {
                      setCaughtUp(false);
                      setEpisode(Math.max(0, parseInt(e.target.value) || 0));
                    }}
                  />
                )}
              </div>
            </motion.div>

            <ServicePicker
              value={service}
              onChange={setService}
              suggestions={suggestServices(parseTmdbData(show.tmdbData), sources)}
            />
            {(() => {
              // Show how this network resolves on tiles when it's
              // carried by another source or known by a different name.
              // Quiet when no transform applies.
              const displayed = getDisplaySourceName(service, sources);
              if (!service || !displayed || displayed.toLowerCase() === service.toLowerCase())
                return null;
              return (
                <p className="text-[10px] text-zinc-400 dark:text-zinc-500 -mt-2 px-1">
                  Tiles show this as{" "}
                  <span className="font-bold text-zinc-500 dark:text-zinc-400">{displayed}</span>.
                </p>
              );
            })()}

            <button
              onClick={handleSave}
              disabled={saving}
              className="w-full bg-indigo-600 text-white py-4 rounded-2xl font-black shadow-xl hover:bg-indigo-700 active:scale-[0.98] transition-all disabled:opacity-50 flex items-center justify-center gap-2"
            >
              {saving ? <Loader2 className="animate-spin" /> : <Save size={20} />}
              Save Changes
            </button>
          </div>
        </div>
      </motion.div>
    </div>
  );
}
