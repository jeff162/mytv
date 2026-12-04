/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import React, { useEffect, useMemo, useRef, useState } from "react";
import { api } from "../lib/api";
import { useLibrary, type AnnotatedShow } from "../lib/LibraryContext";
import { addChoice, applyChoices, changedMarks, type EpisodeChoice } from "../lib/episodeMarks";
import { statusAfterProgress } from "../lib/showStatus";
import { useToast } from "../lib/ToastContext";
import type { ShowUpdate, TmdbSeasonDetails } from "../lib/types";
import { X, Loader2, Save } from "lucide-react";
import { motion } from "motion/react";
import {
  airedSpecials,
  cn,
  getProgressRecord,
  hasAiredByDate,
  getProgressOpening,
  hasAiredSeasonData,
  getLatestEpisodeFromData,
  parseTmdbData,
  sortSeasonsByAirDate,
  storedSeasonEpisodes,
} from "../lib/utils";
import { getDisplaySourceName, suggestServices } from "../lib/sourceGraph";
import EpisodeList from "./EpisodeList";
import ServicePicker from "./ServicePicker";

// --- Update Progress ---
// - What the user says about episodes is collected as choices and shown as it
//   would leave the show (`draft`). Nothing is written until Save, in one
//   request with one undo; closing discards it.
// - Save sends only what changed, so changing the service, or looking at
//   another season, is not watching something.
// - The season only says which episodes are listed. It opens at Up Next,
//   which the list starts with in view (getProgressOpening): a special, a
//   newly aired season or an episode set back to Not watched; with nothing up
//   next, at the position. A show with no seasons known has no episode list,
//   so its position is typed.
// - TMDB's seasons and episodes are used when they can be had, and otherwise
//   the stored ones, which for some seasons are only a count.
// - The unwatched specials that have aired are counted from the stored ones,
//   whatever season is open, so the count, the line that opens Specials and
//   Skip all agree. Skip all is a choice like the others; one not yet aired
//   is left out, so it is seen when it airs.
// - Unskip all puts every skipped special back to unwatched, one skipped
//   before it aired too, and leaves watched ones. It is a separate button
//   rather than Skip all changing its label, because both can apply at once
//   (old extras skipped, a new one aired).

type Episodes = TmdbSeasonDetails["episodes"];
type Season = {
  seasonNumber: number;
  episodeCount?: number;
  name?: string;
  airDate?: string | null;
};

interface UpdateProgressModalProps {
  show: AnnotatedShow;
  isOpen: boolean;
  onClose: () => void;
  // Optional callback for components that want a hook after a save
  // (e.g., to clear UI state). Library state propagation no longer
  // needs it — handled by LibraryContext's optimistic updateShow.
  onSuccess?: () => void;
  // Opens at the specials, from a card's line naming them.
  atSpecials?: boolean;
}

export default function UpdateProgressModal({
  show,
  isOpen,
  onClose,
  onSuccess,
  atSpecials = false,
}: UpdateProgressModalProps) {
  const { shows, sources, updateProgress, addSource } = useLibrary();
  const toast = useToast();
  // The page holds the show as it was when the dialog opened.
  const current = shows.find((s) => s.id === show.id) ?? show;
  const data = useMemo(() => parseTmdbData(show.tmdbData), [show.tmdbData]);
  const storedSeasons = useMemo<Season[]>(
    () =>
      (data?.seasons ?? []).flatMap((s) =>
        s.season_number === undefined
          ? []
          : [
              {
                seasonNumber: s.season_number,
                episodeCount: s.episode_count,
                name: s.name,
                airDate: s.air_date,
              },
            ],
      ),
    [data],
  );

  // Opens at Up Next, in view (getProgressOpening), or at the specials from
  // a card's line naming them.
  const opening = useMemo(() => getProgressOpening(show), [show]);
  const [season, setSeason] = useState(() => {
    const listed = (n: number) => storedSeasons.some((s) => s.seasonNumber === n);
    if (atSpecials && listed(0)) return 0;
    return listed(opening.season) ? opening.season : (show.currentSeason ?? 1);
  });
  const [choices, setChoices] = useState<EpisodeChoice[]>([]);
  const [service, setService] = useState(show.service ?? "");
  const [fetchedSeasons, setFetchedSeasons] = useState<Season[]>([]);
  const [fetchedEpisodes, setFetchedEpisodes] = useState<Episodes>([]);
  const [loadingEpisodes, setLoadingEpisodes] = useState(false);
  const [saving, setSaving] = useState(false);

  const seasons = fetchedSeasons.length > 0 ? fetchedSeasons : storedSeasons;
  const draft = applyChoices(current, choices);
  const caughtUp =
    choices.some(({ kind }) => kind === "caught-up") && choices.at(-1)?.kind !== "not-watched";
  const choose = (choice: EpisodeChoice) => setChoices((made) => addChoice(made, choice));
  const unwatchedSpecials = airedSpecials({ ...current, marks: draft.marks }).filter(
    (special) => special.state === "unwatched",
  );
  const skippedSpecials = draft.marks.filter(
    (mark) => mark.seasonNumber === 0 && mark.state === "skipped",
  );
  const unskipAllSpecials = () =>
    setChoices((made) =>
      skippedSpecials.reduce(
        (all, mark) =>
          addChoice(all, { kind: "not-watched", season: 0, episode: mark.episodeNumber }),
        made,
      ),
    );
  const skipAllSpecials = () => {
    const stored = storedSeasonEpisodes(data, 0) ?? [];
    setChoices((made) =>
      unwatchedSpecials.reduce(
        (all, { episode }) =>
          addChoice(all, {
            kind: "skip",
            season: 0,
            episode,
            tmdbEpisodeId: stored.find((e) => e.episodeNumber === episode)?.id,
          }),
        made,
      ),
    );
  };

  useEffect(() => {
    if (!isOpen || !show.tmdbId) return;
    let closed = false;
    const fetchShowDetails = async () => {
      try {
        const result = await api.getShowDetails(show.tmdbId!);
        if (!closed) setFetchedSeasons((result.seasons as Season[]) || []);
      } catch (error) {
        console.error("Failed to fetch show details", error);
      }
    };
    fetchShowDetails();
    return () => {
      closed = true;
    };
  }, [isOpen, show.tmdbId]);

  useEffect(() => {
    if (!isOpen || !show.tmdbId) return;
    let replaced = false;
    const fetchEpisodes = async () => {
      setLoadingEpisodes(true);
      setFetchedEpisodes([]);
      try {
        const details = await api.getSeasonDetails(show.tmdbId!, season);
        if (!replaced) setFetchedEpisodes(details.episodes || []);
      } catch (error) {
        console.error("Failed to fetch episodes", error);
      } finally {
        if (!replaced) setLoadingEpisodes(false);
      }
    };
    fetchEpisodes();
    return () => {
      replaced = true;
    };
  }, [isOpen, show.tmdbId, season]);

  const episodes = useMemo<Episodes>(() => {
    if (fetchedEpisodes.length > 0) return fetchedEpisodes;
    if (loadingEpisodes) return [];
    const count = seasons.find((s) => s.seasonNumber === season)?.episodeCount ?? 0;
    return (
      storedSeasonEpisodes(data, season) ??
      Array.from({ length: count }, (_, index) => ({
        episodeNumber: index + 1,
        name: `Episode ${index + 1}`,
        airDate: null,
      }))
    );
  }, [fetchedEpisodes, loadingEpisodes, data, seasons, season]);

  const markCaughtUp = () => {
    const latest = getLatestEpisodeFromData(show.tmdbData);
    const lastAired = seasons
      .filter((s) => s.seasonNumber > 0 && (!s.airDate || hasAiredByDate(s.airDate)))
      .at(-1);
    let position = { season: draft.currentSeason, episode: draft.currentEpisode };
    if (latest) {
      // A position is never in the specials.
      if (latest.season > 0) position = latest;
    } else if (!show.tmdbData && lastAired) {
      position = { season: lastAired.seasonNumber, episode: lastAired.episodeCount || 0 };
    }
    choose({ kind: "caught-up", ...position });
    setSeason(position.season);
  };

  // One save at a time: a second press would find the first's result and
  // offer an undo of nothing.
  const savingRef = useRef(false);
  const handleSave = async () => {
    if (savingRef.current) return;
    savingRef.current = true;
    setSaving(true);
    try {
      // Auto-add new source if it doesn't exist. Reads from
      // context's sources list — no per-save fetch needed.
      const exists = sources.some((s) => s.name.toLowerCase() === service.toLowerCase());
      if (!exists && service && service !== "Other" && service !== "Unknown") {
        await addSource({ name: service, type: "streaming", isActive: 1 });
      }

      const marks = changedMarks(current.marks, draft.marks);
      const moved =
        draft.currentSeason !== current.currentSeason ||
        draft.currentEpisode !== current.currentEpisode;
      const watched = moved || marks.some((mark) => mark.state === "watched");
      const updates: ShowUpdate = {};
      if (moved) {
        updates.currentSeason = draft.currentSeason;
        updates.currentEpisode = draft.currentEpisode;
      }
      if (watched || caughtUp) {
        updates.status = statusAfterProgress({
          status: current.status,
          isArchived: !!current.isArchived,
          moved: watched,
          caughtUp,
          hasAired: hasAiredSeasonData(current),
        });
      }
      // Becoming caught up sets the unwatched specials aside, and watching one
      // goes on through them (utils.ts, getProgressRecord).
      Object.assign(
        updates,
        getProgressRecord(
          { ...current, ...draft },
          {
            watched,
            watchedSpecial: marks.some(
              (mark) => mark.seasonNumber === 0 && mark.state === "watched",
            ),
            caughtUp,
          },
        ),
      );
      if (service !== (current.service ?? "")) updates.service = service;

      if (Object.keys(updates).length > 0 || marks.length > 0) {
        const { saved, undo } = updateProgress(show.id, updates, marks);
        if (await saved) toast.undo(`Updated: ${show.title}`, undo);
      }
      onSuccess?.();
      onClose();
    } catch (error) {
      console.error(error);
    } finally {
      savingRef.current = false;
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
        className="w-full max-w-md max-h-[85vh] flex flex-col bg-white dark:bg-zinc-900 rounded-3xl shadow-2xl border border-zinc-200 dark:border-zinc-800"
      >
        <div className="p-6 flex flex-col min-h-0">
          <div className="flex justify-between items-center mb-4">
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

          <div className="flex-1 overflow-y-auto min-h-0 space-y-4">
            <div className="space-y-1.5">
              <label className="text-[10px] uppercase font-bold text-zinc-400 px-1">
                Your Progress
              </label>
              <button
                onClick={markCaughtUp}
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
              {unwatchedSpecials.length > 0 && (
                <button
                  onClick={() => setSeason(0)}
                  className="w-full px-1 text-left text-xs font-bold text-zinc-500 dark:text-zinc-400 hover:text-indigo-600 dark:hover:text-indigo-400 transition-colors"
                >
                  {unwatchedSpecials.length} unwatched{" "}
                  {unwatchedSpecials.length === 1 ? "special" : "specials"}
                </button>
              )}
            </div>

            {seasons.length > 0 ? (
              <div className="space-y-1.5">
                <label
                  htmlFor="update-progress-season"
                  className="text-[10px] uppercase font-bold text-zinc-400 px-1"
                >
                  Season
                </label>
                <select
                  id="update-progress-season"
                  name="update-progress-season"
                  className="w-full bg-zinc-50 dark:bg-zinc-800 border-2 border-zinc-100 dark:border-zinc-700 rounded-xl px-4 py-3 focus:border-indigo-500 outline-none font-bold appearance-none cursor-pointer"
                  value={season}
                  onChange={(e) => setSeason(parseInt(e.target.value))}
                >
                  {sortSeasonsByAirDate(seasons).map((s) => (
                    <option key={s.seasonNumber} value={s.seasonNumber}>
                      {s.name || `Season ${s.seasonNumber}`}
                      {s.airDate ? ` (${s.airDate.split("-")[0]})` : ""}
                      {s.seasonNumber === 0 && unwatchedSpecials.length > 0
                        ? ` · ${unwatchedSpecials.length} unwatched`
                        : ""}
                    </option>
                  ))}
                </select>
                {season === 0 && (unwatchedSpecials.length > 0 || skippedSpecials.length > 0) && (
                  <div className="flex gap-2">
                    {unwatchedSpecials.length > 0 && (
                      <button
                        onClick={skipAllSpecials}
                        className="px-3 py-1.5 rounded-lg text-xs font-bold bg-zinc-100 dark:bg-zinc-800 text-zinc-600 dark:text-zinc-300 hover:bg-zinc-200 dark:hover:bg-zinc-700 transition-colors"
                      >
                        Skip all
                      </button>
                    )}
                    {skippedSpecials.length > 0 && (
                      <button
                        onClick={unskipAllSpecials}
                        className="px-3 py-1.5 rounded-lg text-xs font-bold bg-zinc-100 dark:bg-zinc-800 text-zinc-600 dark:text-zinc-300 hover:bg-zinc-200 dark:hover:bg-zinc-700 transition-colors"
                      >
                        Unskip all
                      </button>
                    )}
                  </div>
                )}
                <EpisodeList
                  key={season}
                  season={season}
                  episodes={episodes}
                  loading={loadingEpisodes && episodes.length === 0}
                  progress={draft}
                  upNext={opening.season === season ? opening.episode : null}
                  onChoose={choose}
                />
              </div>
            ) : (
              <div className="grid grid-cols-2 gap-4">
                <div className="space-y-1.5">
                  <label
                    htmlFor="update-progress-season"
                    className="text-[10px] uppercase font-bold text-zinc-400 px-1"
                  >
                    Season
                  </label>
                  <input
                    id="update-progress-season"
                    name="update-progress-season"
                    type="number"
                    min="1"
                    className="w-full bg-zinc-50 dark:bg-zinc-800 border-2 border-zinc-100 dark:border-zinc-700 rounded-xl px-4 py-3 focus:border-indigo-500 outline-none font-bold text-center text-base sm:text-sm"
                    value={draft.currentSeason || ""}
                    placeholder="Season #"
                    onChange={(e) =>
                      choose({
                        kind: "up-to",
                        season: Math.max(1, parseInt(e.target.value) || 1),
                        episode: draft.currentEpisode,
                      })
                    }
                  />
                </div>
                <div className="space-y-1.5">
                  <label
                    htmlFor="update-progress-episode"
                    className="text-[10px] uppercase font-bold text-zinc-400 px-1"
                  >
                    Last Episode
                  </label>
                  <input
                    id="update-progress-episode"
                    name="update-progress-episode"
                    type="number"
                    min="0"
                    className="w-full bg-zinc-50 dark:bg-zinc-800 border-2 border-zinc-100 dark:border-zinc-700 rounded-xl px-4 py-3 focus:border-indigo-500 outline-none font-bold text-center text-base sm:text-sm"
                    value={draft.currentEpisode || ""}
                    placeholder="No episodes watched"
                    onChange={(e) =>
                      choose({
                        kind: "up-to",
                        season: draft.currentSeason,
                        episode: Math.max(0, parseInt(e.target.value) || 0),
                      })
                    }
                  />
                </div>
              </div>
            )}
          </div>

          {/* Outside the scrolling part, which would cut off the open list. */}
          <div className="mt-4 flex-shrink-0 space-y-4">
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
          </div>
          <button
            onClick={handleSave}
            disabled={saving}
            className="mt-4 flex-shrink-0 w-full bg-indigo-600 text-white py-4 rounded-2xl font-black shadow-xl hover:bg-indigo-700 active:scale-[0.98] transition-all disabled:opacity-50 flex items-center justify-center gap-2"
          >
            {saving ? <Loader2 className="animate-spin" /> : <Save size={20} />}
            Save Changes
          </button>
        </div>
      </motion.div>
    </div>
  );
}
