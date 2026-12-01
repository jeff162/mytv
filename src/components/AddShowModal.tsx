/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import React, { useMemo, useState } from "react";
import { useAuth } from "../lib/AuthContext";
import { useLibrary } from "../lib/LibraryContext";
import { api, ServerUnreachableError } from "../lib/api";
import { useServerCheck } from "../lib/useServerReachable";
import { X, Loader2, ArrowRight } from "lucide-react";
import { AnimatePresence, motion } from "motion/react";
import PageHeader from "./PageHeader";
import {
  cn,
  firstRegularSeason,
  getLatestEpisodeFromData,
  getRecommendationDetails,
  getTrackedStatus,
  hasAiredByDate,
  parseTmdbData,
  sortSeasonsByAirDate,
  storedSeasonEpisodes,
  withoutSpecials,
} from "../lib/utils";
import type { SearchResult, TmdbSearchSuggestion, TmdbSeasonDetails } from "../lib/types";
import { addedStatus } from "../lib/showStatus";
import ServicePicker from "./ServicePicker";
import RecommendedByField from "./RecommendedByField";
import { useRecs } from "../lib/RecsContext";
import { createLocalEntityId } from "../lib/syncOperations";
import type { RecommenderEntry } from "../lib/recommenders";
import { suggestServices, type ServiceSuggestions } from "../lib/sourceGraph";
import { isSameTmdbTitle, type MediaType } from "../lib/titleIdentity";
import { MediaTypeBadge, MediaTypeChoice } from "./MediaType";

const EMPTY_CUSTOM_INFO = {
  season: 1,
  episode: 0,
  caughtUp: false,
  service: "",
  title: "",
  mediaType: "tv" as MediaType,
};

export default function AddShowModal({
  isOpen,
  onClose,
  enableAI = true,
}: {
  isOpen: boolean;
  onClose: () => void;
  enableAI?: boolean;
}) {
  const { activeProfile } = useAuth();
  const { shows: existingShows, sources, addShow, addSource } = useLibrary();
  const { saveRecommenders } = useRecs();
  // Who recommended it and why, so a show added on a friend's word records
  // both from the start.
  const [recommenders, setRecommenders] = useState<RecommenderEntry[]>([]);
  const [notes, setNotes] = useState("");
  const [step, setStep] = useState<"search" | "confirm" | "manual">(enableAI ? "search" : "manual");
  const [titleInput, setTitleInput] = useState("");
  const [loading, setLoading] = useState(false);
  const [suggestions, setSuggestions] = useState<any[]>([]);
  // The text `suggestions` were searched for, or null when they answer
  // none. Enter on the same text opens from them instead of searching
  // TMDB again.
  const [suggestionsFor, setSuggestionsFor] = useState<string | null>(null);
  const [showSuggestions, setShowSuggestions] = useState(false);
  const [showAllResults, setShowAllResults] = useState(false);
  const [details, setDetails] = useState<SearchResult | null>(null);
  const [serviceSuggestions, setServiceSuggestions] = useState<ServiceSuggestions>();
  const [episodes, setEpisodes] = useState<any[]>([]);
  const [loadingEpisodes, setLoadingEpisodes] = useState(false);
  const [customInfo, setCustomInfo] = useState<{
    season: number;
    episode: number;
    caughtUp: boolean;
    service: string;
    title: string;
    // Manual entry's TV / Movie choice; a TMDB result carries its own.
    mediaType: MediaType;
  }>(EMPTY_CUSTOM_INFO);
  // The search result being added. `details` outlives the confirm step
  // (Back, then manual entry), so it counts only there: a title entered by
  // hand takes nothing from an earlier result, least of all its TMDB id
  // under a different media type.
  const picked = step === "confirm" ? details : null;
  // A position or being caught up starts the show without being told to.
  const started =
    customInfo.caughtUp ||
    customInfo.episode > 0 ||
    customInfo.season > (firstRegularSeason(withoutSpecials(details?.seasons)) ?? 1);
  const mediaType: MediaType = picked ? picked.mediaType : customInfo.mediaType;
  // A movie has no position to set and no service to pick: its
  // availability comes from all its TMDB providers (architecture.md →
  // Titles: TV and movies).
  const isMovie = mediaType === "movie";
  const pickedYear = getRecommendationDetails(picked?.tmdbData)?.year;

  // Manual entry has no TMDB id to check, so a title already in the
  // library only warns: titles can repeat (a remake, a foreign original).
  // A series and a film of one name are two titles, so the type must match
  // too. Flutter's Add Show does the same (`_sameTitleShow` in
  // `add_show_dialog.dart`).
  const sameTitleShow = useMemo(() => {
    const key = customInfo.title.trim().toLowerCase();
    return key
      ? existingShows.find(
          (show) =>
            show.mediaType === customInfo.mediaType && show.title.trim().toLowerCase() === key,
        )
      : undefined;
  }, [customInfo.title, customInfo.mediaType, existingShows]);

  // Search goes through the server. Offline the show is entered by hand,
  // which is saved like any other change and syncs later.
  const [searchOffline, setSearchOffline] = useState(false);
  const { reachable } = useServerCheck(isOpen && enableAI);
  const goManualOffline = React.useCallback((title: string) => {
    setSearchOffline(true);
    setShowSuggestions(false);
    setCustomInfo((prev) => ({ ...prev, title: prev.title || title }));
    setStep("manual");
  }, []);
  React.useEffect(() => {
    if (isOpen && enableAI && !reachable && step === "search") goManualOffline(titleInput);
  }, [isOpen, enableAI, reachable, step, titleInput, goManualOffline]);
  React.useEffect(() => {
    if (reachable) setSearchOffline(false);
  }, [reachable]);

  // Debounced suggestion fetch. Not while a result is opening: picking a
  // suggestion puts its title in the box, and Enter searches already, so
  // either would otherwise send TMDB a second search for the same title.
  React.useEffect(() => {
    if (loading) return;
    const timer = setTimeout(async () => {
      if (titleInput.trim().length >= 3 && step === "search") {
        try {
          const data = await api.searchSuggestions(titleInput);
          const results = data.results || [];

          // Map shows and mark if they are already in the library
          const mapped = results.map((s) => {
            const existing = existingShows.find((existing) => isSameTmdbTitle(existing, s));
            return {
              ...s,
              isTracking: !!existing,
              existingStatus: existing ? getTrackedStatus(existing) : undefined,
            };
          });

          setSuggestions(mapped);
          setSuggestionsFor(titleInput);
          setShowSuggestions(true);
        } catch (error) {
          if (error instanceof ServerUnreachableError) goManualOffline(titleInput);
          else console.error("Suggestion fetch failed", error);
        }
      } else {
        setSuggestions([]);
        setSuggestionsFor(null);
        setShowSuggestions(false);
        setShowAllResults(false);
      }
    }, 400);

    return () => clearTimeout(timer);
  }, [titleInput, step, loading, existingShows, goManualOffline]);

  // Opens the confirm step on a search result, or manual entry with the
  // title filled in when there is none.
  // Specials have no position (episodeMarks.ts), so they are not offered.
  const openResult = async (fetchResult: () => Promise<SearchResult>, fallbackTitle: string) => {
    setLoading(true);
    setShowSuggestions(false);
    try {
      const result = await fetchResult();
      setDetails(result);
      const initialSeason = firstRegularSeason(withoutSpecials(result.seasons)) ?? 1;

      // A service is picked for the user only when exactly one of their
      // sources carries the show; otherwise the picker offers the choices.
      const suggestions =
        result.mediaType === "movie"
          ? undefined
          : suggestServices(parseTmdbData(result.tmdbData), sources);
      setServiceSuggestions(suggestions);
      setCustomInfo((prev) => ({
        ...prev,
        service: suggestions?.matches.length === 1 ? suggestions.matches[0] : "",
        title: result.title,
        season: initialSeason,
      }));
      setStep("confirm");
    } catch (err) {
      if (err instanceof ServerUnreachableError) setSearchOffline(true);
      else console.error(err);
      setCustomInfo((prev) => ({ ...prev, title: fallbackTitle }));
      setStep("manual");
    } finally {
      setLoading(false);
    }
  };

  // Enter or the arrow takes TMDB's first result for the typed title,
  // TV or movie; the confirm step's badge shows which it found.
  // Suggestions already loaded for the same text answer it: the first is
  // what `/api/search` would open, so it opens by id without searching
  // again, and none found goes to manual entry as a search with no match
  // does.
  const handleSearch = () => {
    const query = titleInput;
    if (!query.trim()) return;
    if (suggestionsFor === query) {
      const first: TmdbSearchSuggestion | undefined = suggestions[0];
      if (first) {
        void openResult(() => api.getSearchResult(first.mediaType, first.tmdbId), query);
      } else {
        setShowSuggestions(false);
        setCustomInfo((prev) => ({ ...prev, title: query }));
        setStep("manual");
      }
      return;
    }
    void openResult(() => api.searchShow(query), query);
  };

  const handleSuggestionClick = (suggestion: TmdbSearchSuggestion) => {
    setTitleInput(suggestion.title);
    void openResult(
      () => api.getSearchResult(suggestion.mediaType, suggestion.tmdbId),
      suggestion.title,
    );
  };

  // The chosen season's episodes: from the result's details when they
  // hold them, else from TMDB.
  React.useEffect(() => {
    const tmdbId = details?.mediaType === "movie" ? undefined : details?.tmdbId;
    if (tmdbId && customInfo.season !== undefined) {
      const showEpisodes = (list: TmdbSeasonDetails["episodes"]) => {
        setEpisodes(list);
        // An episode past the new season's end goes back to not started.
        if (list.length > 0 && customInfo.episode > list.length) {
          setCustomInfo((prev) => ({ ...prev, episode: 0 }));
        }
      };
      const stored = storedSeasonEpisodes(details?.tmdbData, customInfo.season);
      if (stored) {
        setLoadingEpisodes(false);
        showEpisodes(stored);
        return;
      }
      const fetchEpisodes = async () => {
        setLoadingEpisodes(true);
        setEpisodes([]); // Clear current episodes while fetching
        try {
          const data = await api.getSeasonDetails(tmdbId, customInfo.season);
          showEpisodes(data.episodes || []);
        } catch (error) {
          console.error("Failed to fetch episodes", error);
          setEpisodes([]);
        } finally {
          setLoadingEpisodes(false);
        }
      };
      fetchEpisodes();
    }
  }, [details?.tmdbId, details?.mediaType, details?.tmdbData, customInfo.season]);

  const handleSave = async (start: boolean) => {
    if (!activeProfile) return;

    try {
      const showTitle = picked ? picked.title : customInfo.title;
      if (!showTitle) return;

      const selectedService = isMovie ? "" : customInfo.service.trim();

      let finalSeason = customInfo.season;
      let finalEpisode = customInfo.episode;
      let lastAcknowledged = null;

      // For ai-mode results without nested tmdbData, fall back to
      // the search result itself (it carries `seasons` directly).
      const dataForLatest = picked?.tmdbData ? parseTmdbData(picked.tmdbData) : (picked ?? null);

      // A movie keeps the default position, which nothing reads, whatever
      // the form held for an earlier TV result.
      if (isMovie) {
        finalSeason = EMPTY_CUSTOM_INFO.season;
        finalEpisode = EMPTY_CUSTOM_INFO.episode;
      }

      // When "Caught Up" is clicked, ensure we set the currently watched progress to the latest
      const caughtUp = !isMovie && customInfo.caughtUp;
      if (caughtUp) {
        const latest = getLatestEpisodeFromData(dataForLatest);
        if (latest) {
          finalSeason = latest.season;
          finalEpisode = latest.episode;
        }
      }

      // Also set the lastAcknowledgedEpisode to the latest to suppress immediate notifications
      if (picked && !isMovie) {
        const latest = getLatestEpisodeFromData(dataForLatest);
        if (latest) {
          lastAcknowledged = `S${latest.season}E${latest.episode}`;
        }
      }

      // Auto-add new source if it doesn't exist. Reads sources from
      // context (no per-add fetch) and goes through addSource so the
      // optimistic refetch surfaces the new source everywhere.
      const exists = sources.some((s) => s.name.toLowerCase() === selectedService.toLowerCase());
      if (!exists && selectedService) {
        await addSource({ name: selectedService, type: "streaming", isActive: 1 });
      }

      const showId = createLocalEntityId("show");
      const created = await addShow({
        id: showId,
        title: showTitle,
        service: selectedService || null,
        mediaType,
        tmdbId: picked?.tmdbId || null,
        currentSeason: finalSeason,
        currentEpisode: finalEpisode,
        status: addedStatus({
          isMovie,
          start,
          caughtUp,
          hasAired: !!getLatestEpisodeFromData(dataForLatest),
          season: finalSeason,
          episode: finalEpisode,
          firstSeason: firstRegularSeason(withoutSpecials(details?.seasons)) ?? 1,
        }),
        posterUrl: picked?.posterUrl || "",
        nextEpisodeReleaseDate: picked?.nextEpisodeReleaseDate || null,
        lastAiredDate: picked?.lastAiredDate || null,
        totalSeasons: picked?.totalSeasons || null,
        totalEpisodes: picked?.totalEpisodes || null,
        tmdbData: picked?.tmdbData || picked || null,
        lastAcknowledgedEpisode: lastAcknowledged,
        comments: notes.trim() ? notes : null,
      });
      if (created && recommenders.length > 0) {
        await saveRecommenders("show", created.id, recommenders);
      }
      onClose();
    } catch (error) {
      console.error(error);
    }
  };

  const handleCancelAction = () => {
    if (!enableAI) {
      setCustomInfo(EMPTY_CUSTOM_INFO);
    } else {
      setStep("search");
    }
  };

  if (!isOpen) return null;

  const nonTrackingCount = suggestions.filter((s) => !s.isTracking).length;
  const visibleSuggestions = showAllResults
    ? suggestions
    : nonTrackingCount === 0 || suggestions.length === 1
      ? suggestions.slice(0, 3)
      : suggestions.filter((s) => !s.isTracking).slice(0, 3);

  const hasHiddenSuggestions = !showAllResults && suggestions.length > visibleSuggestions.length;

  return (
    <div className="fixed inset-0 z-[70] flex items-end sm:items-center justify-center p-4 bg-black/60 backdrop-blur-sm">
      <motion.div
        initial={{ y: "100%", opacity: 0 }}
        animate={{ y: 0, opacity: 1 }}
        exit={{ y: "100%", opacity: 0 }}
        className="w-full max-w-lg bg-white dark:bg-zinc-900 rounded-3xl shadow-2xl border border-zinc-200 dark:border-zinc-800 max-h-[85vh] flex flex-col overflow-hidden"
      >
        <div className="p-5 flex flex-col min-h-0 overflow-hidden">
          <PageHeader
            title={step === "manual" ? "Manual Entry" : "Add Title"}
            subtitle={step === "manual" ? "Enter manually" : "Search shows and movies"}
            hideProfile
            rightContent={
              <button
                onClick={onClose}
                className="p-2 text-zinc-400 hover:text-zinc-600 transition-colors"
              >
                <X size={20} />
              </button>
            }
          />

          <div className="flex-1 overflow-y-auto min-h-0">
            {step === "search" ? (
              <div className="space-y-4">
                <div className="relative">
                  <input
                    id="add-show-title-search"
                    name="add-show-title-search"
                    aria-label="Title to search"
                    autoFocus
                    placeholder="Title..."
                    className="w-full bg-zinc-50 dark:bg-zinc-800 border-2 border-zinc-100 dark:border-zinc-700 rounded-2xl px-5 py-4 focus:border-indigo-500 outline-none text-lg font-bold transition-all"
                    value={titleInput}
                    onChange={(e) => setTitleInput(e.target.value)}
                    onFocus={() => titleInput.length >= 3 && setShowSuggestions(true)}
                    onBlur={() => {
                      // Small delay to allow recommendation clicks to register
                      setTimeout(() => setShowSuggestions(false), 200);
                    }}
                    onKeyDown={(e) => {
                      if (e.key === "Enter") handleSearch();
                    }}
                  />
                  <div className="absolute right-3 top-3">
                    <button
                      disabled={loading || !titleInput}
                      onClick={() => handleSearch()}
                      className="p-2 bg-indigo-600 text-white rounded-xl shadow-lg disabled:opacity-30 transition-all hover:bg-indigo-700 active:scale-90"
                    >
                      {loading ? (
                        <Loader2 className="animate-spin" size={20} />
                      ) : (
                        <ArrowRight size={20} />
                      )}
                    </button>
                  </div>

                  <AnimatePresence>
                    {showSuggestions && suggestions.length > 0 && (
                      <motion.div
                        initial={{ opacity: 0, height: 0 }}
                        animate={{ opacity: 1, height: "auto" }}
                        exit={{ opacity: 0, height: 0 }}
                        className="z-50 mt-2 bg-white dark:bg-zinc-800 rounded-2xl shadow-xl border border-zinc-100 dark:border-zinc-700 overflow-hidden shrink-0"
                        // Pre-empt blur events to prevent disappearing
                        onMouseDown={(e) => e.preventDefault()}
                      >
                        <div
                          className={cn(
                            "overflow-y-auto",
                            showAllResults
                              ? "max-h-[220px] sm:max-h-[320px]"
                              : "max-h-[140px] sm:max-h-[220px]",
                          )}
                        >
                          {visibleSuggestions.map((s) => (
                            <button
                              key={`${s.mediaType}-${s.tmdbId}`}
                              onClick={() => !s.isTracking && handleSuggestionClick(s)}
                              className={cn(
                                "w-full flex items-center gap-3 p-3 transition-colors text-left group border-b border-zinc-50 dark:border-zinc-700 last:border-0",
                                s.isTracking
                                  ? "opacity-60 cursor-default bg-zinc-50/50 dark:bg-zinc-800/50"
                                  : "hover:bg-zinc-50 dark:hover:bg-zinc-700/50 cursor-pointer",
                              )}
                            >
                              <div className="w-10 h-14 bg-zinc-100 dark:bg-zinc-700 rounded overflow-hidden flex-shrink-0">
                                {s.posterUrl && (
                                  <img
                                    src={s.posterUrl}
                                    className="w-full h-full object-cover"
                                    referrerPolicy="no-referrer"
                                  />
                                )}
                              </div>
                              <div className="flex-1 min-w-0">
                                <p
                                  className={cn(
                                    "font-bold text-zinc-900 dark:text-zinc-100 transition-colors truncate text-sm",
                                    !s.isTracking && "group-hover:text-indigo-600",
                                  )}
                                >
                                  {s.title}
                                </p>
                                <div className="flex items-center gap-2">
                                  <MediaTypeBadge mediaType={s.mediaType} />
                                  {s.year && (
                                    <p className="text-[10px] text-zinc-500 font-medium">
                                      {s.year}
                                    </p>
                                  )}
                                  {s.isTracking && (
                                    <span className="text-[9px] font-black uppercase tracking-wider px-1.5 py-0.5 rounded-sm bg-indigo-100 text-indigo-700 dark:bg-indigo-900/30 dark:text-indigo-300">
                                      {s.existingStatus === "want-to-watch"
                                        ? "Want to Watch"
                                        : s.existingStatus === "archived"
                                          ? "Archived"
                                          : s.existingStatus === "completed"
                                            ? "Completed"
                                            : "Tracking"}
                                    </span>
                                  )}
                                </div>
                              </div>
                            </button>
                          ))}
                        </div>

                        {hasHiddenSuggestions && (
                          <button
                            onMouseDown={(e) => {
                              e.preventDefault();
                              setShowAllResults(true);
                            }}
                            className="w-full py-2.5 bg-zinc-50 dark:bg-zinc-700/30 text-indigo-600 dark:text-indigo-400 text-[10px] font-black uppercase tracking-widest hover:bg-zinc-100 dark:hover:bg-zinc-700 transition-colors"
                          >
                            See All {suggestions.length} Results
                          </button>
                        )}
                      </motion.div>
                    )}
                  </AnimatePresence>
                </div>

                <button
                  onClick={() => setStep("manual")}
                  className="w-full py-4 border-2 border-dashed border-zinc-100 dark:border-zinc-800 rounded-2xl text-zinc-400 font-black uppercase tracking-widest text-[10px] hover:border-indigo-200 dark:hover:border-indigo-900/40 hover:text-indigo-600 transition-colors"
                >
                  Skip search and enter manually
                </button>
              </div>
            ) : (
              <div className="space-y-4">
                {step === "manual" && searchOffline && (
                  <p className="text-xs italic text-zinc-500 dark:text-zinc-400">
                    Search needs a connection to MyTV. Enter the title here; it syncs when you're
                    back online.
                  </p>
                )}
                {step === "confirm" ? (
                  <div className="space-y-4">
                    <div className="flex gap-4 p-3 bg-zinc-50 dark:bg-zinc-900/40 rounded-2xl border border-zinc-100 dark:border-zinc-800">
                      <div className="w-14 h-20 bg-zinc-200 dark:bg-zinc-700 rounded-lg overflow-hidden flex-shrink-0 shadow-sm">
                        {details?.posterUrl && (
                          <img
                            src={details.posterUrl}
                            className="w-full h-full object-cover"
                            referrerPolicy="no-referrer"
                          />
                        )}
                      </div>
                      <div className="flex-1 min-w-0 flex flex-col justify-center">
                        <h3 className="font-bold text-base truncate text-zinc-900 dark:text-zinc-100 uppercase tracking-tight leading-none mb-1">
                          {details?.title}
                        </h3>
                        <div className="flex items-center gap-2 mb-1">
                          <MediaTypeBadge mediaType={mediaType} />
                          {pickedYear && (
                            <p className="text-[10px] text-zinc-500 font-medium">{pickedYear}</p>
                          )}
                        </div>
                        <p className="text-[10px] text-zinc-500 line-clamp-2 italic leading-tight">
                          {details?.description ? details.description : "No description available."}
                        </p>
                      </div>
                    </div>
                    {!isMovie && (
                      <ServicePicker
                        value={customInfo.service}
                        onChange={(val) => setCustomInfo({ ...customInfo, service: val })}
                        suggestions={serviceSuggestions}
                        label="Streaming Service"
                      />
                    )}
                  </div>
                ) : (
                  <div className="space-y-3">
                    <div className="space-y-1">
                      <label
                        htmlFor="add-show-custom-title"
                        className="text-[10px] uppercase font-bold text-zinc-400 px-1 tracking-widest"
                      >
                        Title
                      </label>
                      <input
                        id="add-show-custom-title"
                        name="add-show-custom-title"
                        placeholder="Title..."
                        className="w-full bg-zinc-50 dark:bg-zinc-800 border-2 border-zinc-100 dark:border-zinc-700 rounded-2xl px-4 py-3 focus:border-indigo-500 outline-none font-bold"
                        value={customInfo.title}
                        onChange={(e) => setCustomInfo({ ...customInfo, title: e.target.value })}
                      />
                      {sameTitleShow && (
                        <p className="text-xs font-medium text-orange-500 px-1">
                          You already have a {isMovie ? "movie" : "show"} called “
                          {sameTitleShow.title}”.
                        </p>
                      )}
                    </div>
                    <MediaTypeChoice
                      value={customInfo.mediaType}
                      onChange={(value) => setCustomInfo({ ...customInfo, mediaType: value })}
                    />
                    {!isMovie && (
                      <ServicePicker
                        value={customInfo.service}
                        onChange={(val) => setCustomInfo({ ...customInfo, service: val })}
                      />
                    )}
                  </div>
                )}

                {!isMovie && (
                  <>
                    <div className="grid grid-cols-2 gap-3">
                      <div className="space-y-1">
                        <label
                          htmlFor="add-show-season"
                          className="text-[10px] uppercase font-bold text-zinc-400 px-1 tracking-widest"
                        >
                          Season
                        </label>
                        {picked?.tmdbId && withoutSpecials(picked.seasons).length > 0 ? (
                          <select
                            id="add-show-season"
                            name="add-show-season"
                            disabled={customInfo.caughtUp}
                            className="w-full bg-zinc-50 dark:bg-zinc-800 border-2 border-zinc-100 dark:border-zinc-700 rounded-xl px-3 py-2.5 focus:border-indigo-500 outline-none font-bold text-sm appearance-none cursor-pointer disabled:opacity-30 transition-all shadow-sm"
                            value={customInfo.season}
                            onChange={(e) =>
                              setCustomInfo({
                                ...customInfo,
                                season: parseInt(e.target.value) || 0,
                                episode: 0,
                              })
                            }
                          >
                            {sortSeasonsByAirDate(withoutSpecials(picked.seasons)).map((s: any) => (
                              <option key={s.seasonNumber} value={s.seasonNumber}>
                                {s.name || `Season ${s.seasonNumber}`}
                                {s.airDate ? ` (${s.airDate.split("-")[0]})` : ""}
                              </option>
                            ))}
                          </select>
                        ) : (
                          <input
                            id="add-show-season"
                            name="add-show-season"
                            type="number"
                            min="1"
                            disabled={customInfo.caughtUp}
                            className="w-full bg-zinc-50 dark:bg-zinc-800 border-2 border-zinc-100 dark:border-zinc-700 rounded-xl px-3 py-2.5 focus:border-indigo-500 outline-none font-bold text-center text-base sm:text-sm disabled:opacity-30 transition-all shadow-sm"
                            value={customInfo.season || ""}
                            placeholder="Season #"
                            onChange={(e) =>
                              setCustomInfo({
                                ...customInfo,
                                season: Math.max(1, parseInt(e.target.value) || 1),
                              })
                            }
                          />
                        )}
                      </div>
                      <div className="space-y-1">
                        <label
                          htmlFor="add-show-episode"
                          className="text-[10px] uppercase font-bold text-zinc-400 px-1 tracking-widest"
                        >
                          Last Episode
                        </label>
                        {picked?.tmdbId ? (
                          <div className="relative">
                            <select
                              id="add-show-episode"
                              name="add-show-episode"
                              disabled={loadingEpisodes || customInfo.caughtUp}
                              className="w-full bg-zinc-50 dark:bg-zinc-800 border-2 border-zinc-100 dark:border-zinc-700 rounded-xl px-3 py-2.5 focus:border-indigo-500 outline-none font-bold text-sm appearance-none cursor-pointer disabled:opacity-30 transition-all shadow-sm"
                              value={customInfo.episode}
                              onChange={(e) =>
                                setCustomInfo({
                                  ...customInfo,
                                  episode: parseInt(e.target.value) || 0,
                                })
                              }
                            >
                              <option value={0}>{loadingEpisodes ? "..." : "Not started"}</option>
                              {episodes.map((e: any) => {
                                const isFuture = e.airDate && !hasAiredByDate(e.airDate);
                                return (
                                  <option key={e.episodeNumber} value={e.episodeNumber}>
                                    Ep {e.episodeNumber}
                                    {isFuture ? ` — ${e.airDate}` : ""}
                                  </option>
                                );
                              })}
                            </select>
                          </div>
                        ) : (
                          <input
                            id="add-show-episode"
                            name="add-show-episode"
                            type="number"
                            min="0"
                            disabled={customInfo.caughtUp}
                            className="w-full bg-zinc-50 dark:bg-zinc-800 border-2 border-zinc-100 dark:border-zinc-700 rounded-xl px-3 py-2.5 focus:border-indigo-500 outline-none font-bold text-center text-base sm:text-sm disabled:opacity-30 transition-all shadow-sm"
                            value={customInfo.episode || ""}
                            placeholder="Not started"
                            onChange={(e) =>
                              setCustomInfo({
                                ...customInfo,
                                episode: Math.max(0, parseInt(e.target.value) || 0),
                              })
                            }
                          />
                        )}
                      </div>
                    </div>

                    <div className="flex items-center justify-between px-1 py-1">
                      <div>
                        <p className="text-xs font-black uppercase tracking-widest text-zinc-900 dark:text-zinc-100 leading-none">
                          I'm Caught Up
                        </p>
                        <p className="text-[10px] font-bold text-zinc-400 leading-tight">
                          Watching, waiting for new episodes
                        </p>
                      </div>
                      <button
                        onClick={() => {
                          setCustomInfo({ ...customInfo, caughtUp: !customInfo.caughtUp });
                        }}
                        className={cn(
                          "w-11 h-6 rounded-full transition-all relative flex items-center px-1 border-2",
                          customInfo.caughtUp
                            ? "bg-indigo-600 border-indigo-600"
                            : "bg-zinc-100 dark:bg-zinc-800 border-zinc-200 dark:border-zinc-700",
                        )}
                      >
                        <motion.div
                          animate={{ x: customInfo.caughtUp ? 20 : 0 }}
                          className="w-3.5 h-3.5 bg-white rounded-full shadow-sm"
                        />
                      </button>
                    </div>
                  </>
                )}

                <div className="space-y-1">
                  <label
                    htmlFor="add-show-recommended-by"
                    className="text-[10px] uppercase font-bold text-zinc-400 px-1 tracking-widest"
                  >
                    Recommended by
                  </label>
                  <RecommendedByField
                    id="add-show-recommended-by"
                    value={recommenders}
                    onChange={setRecommenders}
                  />
                </div>

                <div className="space-y-1">
                  <label
                    htmlFor="add-show-notes"
                    className="text-[10px] uppercase font-bold text-zinc-400 px-1 tracking-widest"
                  >
                    Notes
                  </label>
                  <textarea
                    id="add-show-notes"
                    name="add-show-notes"
                    placeholder="Why it's worth watching..."
                    rows={2}
                    value={notes}
                    onChange={(e) => setNotes(e.target.value)}
                    className="w-full bg-zinc-50 dark:bg-zinc-800 border-2 border-zinc-100 dark:border-zinc-700 rounded-xl px-3 py-2.5 focus:border-indigo-500 outline-none text-base sm:text-sm resize-none"
                  />
                </div>

                <div className="flex gap-3 pt-1">
                  <button
                    onClick={handleCancelAction}
                    className="px-4 text-xs font-black uppercase tracking-widest text-zinc-400 hover:text-zinc-900 dark:hover:text-zinc-100 transition-colors"
                  >
                    Back
                  </button>
                  <button
                    onClick={() => void handleSave(false)}
                    disabled={loading || (step === "manual" && !customInfo.title)}
                    className="flex-1 bg-indigo-600 text-white py-3.5 rounded-2xl font-black uppercase tracking-widest shadow-xl shadow-indigo-100 dark:shadow-none hover:bg-indigo-700 active:scale-[0.98] transition-all disabled:opacity-30 flex items-center justify-center gap-2"
                  >
                    {loading && <Loader2 size={16} className="animate-spin" />}
                    {isMovie || !started ? "Want to Watch" : "Add to Watching"}
                  </button>
                </div>
                {!isMovie && !started && (
                  <button
                    onClick={() => void handleSave(true)}
                    disabled={loading || (step === "manual" && !customInfo.title)}
                    className="w-full py-2 rounded-2xl text-xs font-black uppercase tracking-widest text-indigo-600 dark:text-indigo-400 hover:bg-indigo-50 dark:hover:bg-indigo-900/30 transition-colors disabled:opacity-30"
                  >
                    Start Watching
                  </button>
                )}
              </div>
            )}
          </div>
        </div>
      </motion.div>
    </div>
  );
}
