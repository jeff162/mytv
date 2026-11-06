/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import React, { useState, useEffect } from "react";
import { api } from "../lib/api";
import { useLibrary, type AnnotatedShow } from "../lib/LibraryContext";
import type { ShowStatus, ShowUpdate } from "../lib/types";
import { X, Loader2, Save } from "lucide-react";
import { motion, AnimatePresence } from "motion/react";
import {
  cn,
  hasAiredByDate,
  hasNewContent,
  getLatestEpisodeFromData,
  parseTmdbData,
  sortSeasonsByAirDate,
} from "../lib/utils";
import { getDisplaySourceName } from "../lib/sourceGraph";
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
  const isActuallyCaughtUp = show.status === "caught-up" && !initialHasNew;

  let initialSeason = show.currentSeason ?? 1;
  let initialEpisode = show.currentEpisode ?? 0;

  if (show.status === "caught-up" && initialHasNew) {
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
  const [status, setStatus] = useState<ShowStatus>(
    isActuallyCaughtUp ? "caught-up" : show.status === "caught-up" ? "watching" : show.status,
  );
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

      // Reconcile stored status with the chosen position when one of
      // them is implied by the other. The status dropdown defaults
      // to the previous value, so without this the user has to flip
      // it manually after advancing to the last aired episode —
      // which everyone forgets. Reverse direction too: if the user
      // rewinds from caught-up to mid-season, status should reflect
      // that. `completed` and `archived` are explicit terminal-ish
      // choices we leave alone.
      const latest = getLatestEpisodeFromData(show.tmdbData);
      let effectiveStatus: ShowStatus = status;
      if (latest && (status === "watching" || status === "caught-up")) {
        const atOrPastLatest =
          season > latest.season || (season === latest.season && episode >= latest.episode);
        effectiveStatus = atOrPastLatest ? "caught-up" : "watching";
      }

      const updatePayload: ShowUpdate = {
        currentSeason: season,
        currentEpisode: episode,
        status: effectiveStatus,
        service: service,
      };

      if (effectiveStatus === "caught-up" && latest) {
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
              <div className="flex bg-zinc-100 dark:bg-zinc-800 p-1 rounded-2xl gap-1">
                <button
                  onClick={() => setStatus("watching")}
                  className={cn(
                    "flex-1 py-3 rounded-xl text-sm font-extrabold transition-all",
                    status === "watching"
                      ? "bg-white dark:bg-zinc-700 text-zinc-900 dark:text-zinc-100 shadow-sm"
                      : "text-zinc-400 hover:text-zinc-500",
                  )}
                >
                  Watching
                </button>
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

                    setStatus("caught-up");
                    setSeason(lastSeasonNum);
                    setEpisode(lastEpisodeNum);
                  }}
                  className={cn(
                    "flex-1 py-3 rounded-xl text-sm font-extrabold transition-all",
                    status === "caught-up"
                      ? "bg-white dark:bg-zinc-700 text-zinc-900 dark:text-zinc-100 shadow-sm"
                      : "text-zinc-400 hover:text-zinc-500",
                  )}
                >
                  Caught Up
                </button>
              </div>
            </div>

            <AnimatePresence mode="wait">
              {status === "watching" ? (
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
                        onChange={(e) => setSeason(Math.max(1, parseInt(e.target.value) || 1))}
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
                          onChange={(e) => setEpisode(parseInt(e.target.value))}
                        >
                          <option value={0}>
                            {loadingEpisodes ? "..." : "No episodes watched"}
                          </option>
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
                        onChange={(e) => setEpisode(Math.max(0, parseInt(e.target.value) || 0))}
                      />
                    )}
                  </div>
                </motion.div>
              ) : (
                <motion.div
                  key="caught-up-banner"
                  initial={{ opacity: 0, scale: 0.95 }}
                  animate={{ opacity: 1, scale: 1 }}
                  className="p-4 bg-green-50 dark:bg-green-900/10 border border-green-100 dark:border-green-900/20 rounded-2xl text-center"
                >
                  <p className="text-sm font-bold text-green-700 dark:text-green-400">
                    Status: Caught Up
                  </p>
                  <p className="text-xs text-green-600 dark:text-green-500/70 mt-0.5">
                    Watching flow will resume when new episodes air.
                  </p>
                </motion.div>
              )}
            </AnimatePresence>

            <ServicePicker
              value={service}
              onChange={setService}
              tmdbSuggestion={(() => {
                const tmdbMeta = parseTmdbData(show.tmdbData);
                return (
                  tmdbMeta?.service ||
                  (tmdbMeta?.networks && tmdbMeta.networks.length > 0
                    ? tmdbMeta.networks[0].name
                    : undefined)
                );
              })()}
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
