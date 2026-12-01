/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// --- Home Screen Coordination ---
// This is the main "triage" view for the user's active library.
// Shows are bucketed into two states based on progress and TMDB air dates:
// 1. New Releases: shows not being followed here, archived or on a paused
//    source, with something new. We require explicit dismissal of these
//    notifications.
// 2. Available Now: shows being watched that have an episode left.
//
// Caught-up shows are in the Library tab and come back by themselves when
// something airs.
//
// Both lists hold their layout for the visit (heldLayout.ts), so a card can
// outlive its place in the rules; it then shows what became of the show.
//
// Movies have their own view under the Shows | Movies selector
// (MovieWatchList), because a movie has no episodes to step through. The
// selector is remembered on this browser.

import { useState, useEffect, useMemo } from "react";
import { useLibrary, type AnnotatedShow } from "../lib/LibraryContext";
import { getDisplaySourceName } from "../lib/sourceGraph";
import { useToast } from "../lib/ToastContext";
import { CheckCircle2, Plus, Edit3, Bookmark } from "lucide-react";
import { motion, AnimatePresence } from "motion/react";
import {
  getNewReleaseBadge,
  getLastWatchedEpisodeString,
  getUnwatchedCount,
  hasAiredSeasonData,
  getNextEpisodeString,
  getSeasonLabel,
  isCaughtUp,
  parseCalendarDate,
} from "../lib/utils";
import {
  isActiveWatching,
  isAvailableNow,
  newReleaseEpisode,
  watchNowSections,
} from "../lib/watchNowSections";
import { useHeldLayout } from "../lib/useHeldLayout";
import { useWatchLater } from "../lib/useWatchLater";
import UpdateProgressModal from "./UpdateProgressModal";
import ArchiveModal from "./ArchiveModal";
import Portal from "./Portal";

import ProfileButton from "./ProfileButton";
import PageHeader from "./PageHeader";
import { FilterEmptyState, PageFilterButton } from "./PageFilter";
import { filterShows } from "../lib/pageFilter";
import { usePageFilter } from "../lib/usePageFilter";
import { cn } from "../lib/utils";
import MovieWatchList from "./MovieWatchList";
import { LetterStrip, ListControls, SearchEmptyState } from "./ListControls";
import { matchesSearch, SORT_CHOICES, sortTitles } from "../lib/listControls";
import { useListSort } from "../lib/useListSort";

type WatchNowView = "shows" | "movies";

const VIEW_KEY = "mytv_watch_now_view";

function readStoredView(): WatchNowView {
  try {
    return localStorage.getItem(VIEW_KEY) === "movies" ? "movies" : "shows";
  } catch {
    return "shows";
  }
}

export default function WatchNow({ onAddClick }: { onAddClick: () => void }) {
  const { shows, sources, loading, refreshIfDue, markWatched, updateShow, dismissNotification } =
    useLibrary();
  const toast = useToast();
  const [showUpdateModal, setShowUpdateModal] = useState<AnnotatedShow | null>(null);
  const [showNotesModal, setShowNotesModal] = useState<AnnotatedShow | null>(null);
  const [view, setViewState] = useState<WatchNowView>(readStoredView);
  const setView = (next: WatchNowView) => {
    setViewState(next);
    try {
      localStorage.setItem(VIEW_KEY, next);
    } catch {
      // Remembering the view is a convenience; it still switches.
    }
  };

  // Wrapper around the LibraryContext markWatched that also shows an
  // undo toast. The undo comes from the context, which knows the
  // progress just before this click even when an earlier click has not
  // re-rendered yet.
  const handleMarkWatched = (show: AnnotatedShow) => {
    toast.undo(`Marked watched: ${show.title}`, markWatched(show));
  };

  // Once-per-day TMDB resync; whether it is due is LibraryContext's.
  useEffect(() => {
    const checkAutoRefresh = async () => {
      try {
        await refreshIfDue();
      } catch (e) {
        console.error("Auto-refresh failed", e);
      }
    };

    // Delay auto-refresh slightly to prioritize initial content render
    const timeoutId = setTimeout(checkAutoRefresh, 1500);
    return () => clearTimeout(timeoutId);
  }, [refreshIfDue]);

  // The card stays for the visit, where the same button takes the show back.
  const watchLater = useWatchLater();
  const toggleWatchLater = (show: AnnotatedShow) => {
    if (show.status === "want-to-watch") {
      void updateShow(show.id, { status: "watching" });
      return;
    }
    watchLater(show);
  };

  const startWatchingNewRelease = (show: AnnotatedShow) =>
    updateShow(show.id, {
      status: "watching",
      isArchived: 0,
      lastWatchedAt: Date.now(),
    });

  const pageFilter = usePageFilter("watchNow");
  const { filter, recommenders } = pageFilter;
  const [search, setSearch] = useState("");
  const searching = search.trim() !== "";
  const { sort, setSort } = useListSort("watchNow");
  const listedShows = useMemo(
    () =>
      filterShows(shows, recommenders, filter, "watchNow").filter((show) =>
        matchesSearch(show.title, search),
      ),
    [shows, recommenders, filter, search],
  );
  // Choosing what to list starts a new visit.
  const viewKey = `${sort}|${search.trim()}|${pageFilter.viewKey}`;
  const liveLayout = useMemo(() => {
    const sections = watchNowSections(listedShows);
    // Last watched is the rule's own order, which counts a show never
    // watched from when it was added.
    const availableNow =
      sort === SORT_CHOICES.watchNow[0]
        ? sections.availableNow
        : sortTitles(sections.availableNow, sort, sources);
    return [
      { key: "newReleases", ids: sections.newReleases.map((show) => show.id) },
      { key: "availableNow", ids: availableNow.map((show) => show.id) },
    ];
  }, [listedShows, sort, sources]);
  // Looked up in the whole library, so an edit that takes a show out of the
  // page filter leaves its card in place.
  const showsById = useMemo(() => new Map(shows.map((show) => [show.id, show])), [shows]);
  const presentIds = useMemo(() => new Set(showsById.keys()), [showsById]);
  const layout = useHeldLayout(liveLayout, presentIds, `${view}|${viewKey}`, !loading);
  const sectionShows = (key: string) =>
    (layout.find((section) => section.key === key)?.ids ?? []).flatMap(
      (id) => showsById.get(id) ?? [],
    );
  const newReleases = sectionShows("newReleases");
  const availableNow = sectionShows("availableNow");

  if (loading) return <div className="flex justify-center p-12 text-zinc-400">Loading...</div>;

  return (
    <div className="p-4 pb-24">
      <PageHeader
        title="Watch Now"
        subtitle="Find something to watch now"
        rightContent={
          <>
            <PageFilterButton page="watchNow" state={pageFilter} />
            <button
              onClick={onAddClick}
              className="p-1.5 bg-indigo-600 text-white rounded-lg shadow-sm hover:bg-indigo-700 transition-transform active:scale-95 shrink-0"
            >
              <Plus size={20} />
            </button>
          </>
        }
      />

      <ListControls
        search={search}
        onSearch={setSearch}
        sort={view === "shows" ? { list: "watchNow", value: sort, onChange: setSort } : undefined}
        className="-mt-2 mb-4"
      />

      <div
        role="tablist"
        aria-label="Shows or movies"
        className="flex bg-zinc-100 dark:bg-zinc-800 p-1 rounded-xl mb-4"
      >
        {(["shows", "movies"] as const).map((option) => (
          <button
            key={option}
            role="tab"
            aria-selected={view === option}
            onClick={() => setView(option)}
            className={cn(
              "flex-1 px-3 py-1.5 rounded-lg text-xs font-bold transition-all whitespace-nowrap",
              view === option
                ? "bg-white dark:bg-zinc-700 shadow-sm text-zinc-900 dark:text-zinc-100"
                : "text-zinc-500",
            )}
          >
            {option === "shows" ? "Shows" : "Movies"}
          </button>
        ))}
      </div>

      {view === "movies" ? (
        <MovieWatchList
          key={viewKey}
          movies={listedShows}
          searching={searching}
          library={shows}
          sources={sources}
          emptyState={
            searching ? (
              <SearchEmptyState onClearFilter={pageFilter.isOn ? pageFilter.clear : undefined} />
            ) : pageFilter.isOn ? (
              <FilterEmptyState onClear={pageFilter.clear} />
            ) : (
              <p className="text-sm text-zinc-400 italic text-center py-8">
                No movies to watch yet. Add one with +.
              </p>
            )
          }
        />
      ) : (
        <>
          {sort === "title" && <LetterStrip titles={availableNow} />}
          {newReleases.length > 0 && (
            <section className="mb-10">
              <div className="sticky top-0 -mx-4 px-4 py-3 bg-indigo-50/90 dark:bg-indigo-950/90 backdrop-blur-md z-20 mb-4 border-b border-indigo-100/50 dark:border-indigo-900/50 flex items-center justify-between">
                <h2 className="text-xs uppercase tracking-[0.2em] text-indigo-600 dark:text-indigo-400 font-black flex items-center gap-2">
                  <span className="w-2 h-2 bg-indigo-600 rounded-full animate-pulse" />
                  New Releases
                </h2>
                <span className="text-[10px] bg-indigo-600 text-white px-2 py-0.5 rounded-full font-bold">
                  {newReleases.length}
                </span>
              </div>
              <div className="space-y-3 px-1">
                <AnimatePresence mode="popLayout">
                  {newReleases.map((show) => {
                    const latest = newReleaseEpisode(show);
                    const badge = getNewReleaseBadge(show);

                    return (
                      <motion.div
                        layout
                        initial={{ opacity: 0, x: -20 }}
                        animate={{ opacity: 1, x: 0 }}
                        exit={{ opacity: 0, scale: 0.95 }}
                        key={`new-${show.id}`}
                        className="bg-indigo-50/30 dark:bg-indigo-900/10 rounded-2xl p-3 border border-indigo-100 dark:border-indigo-900/50 flex gap-4"
                      >
                        <div className="w-12 h-16 bg-indigo-100 dark:bg-indigo-900 rounded-lg overflow-hidden flex-shrink-0 relative">
                          {show.posterUrl && (
                            <img
                              src={show.posterUrl}
                              className="w-full h-full object-cover"
                              referrerPolicy="no-referrer"
                            />
                          )}
                        </div>
                        <div className="flex-1 min-w-0">
                          <div className="flex justify-between items-start">
                            <div className="min-w-0">
                              <h3 className="font-bold text-zinc-900 dark:text-zinc-100 text-sm truncate">
                                {show.title}
                              </h3>
                              {latest && badge && (
                                <div className="flex items-center gap-2 mt-0.5">
                                  <p className="text-[10px] text-indigo-600 dark:text-indigo-400 font-black uppercase">
                                    {badge.type === "season"
                                      ? `${getSeasonLabel(show.tmdbData, badge.season, "long")} available`
                                      : `${badge.count ?? 1} new ${(badge.count ?? 1) === 1 ? "episode" : "episodes"}`}
                                  </p>
                                  {badge.type === "season" &&
                                    show.currentSeason < (badge.season ?? 0) && (
                                      <span className="text-[8px] bg-red-500 text-white px-1.5 py-0.5 rounded font-black uppercase tracking-wider">
                                        New Season
                                      </span>
                                    )}
                                </div>
                              )}
                            </div>
                            {latest && (
                              <button
                                onClick={() =>
                                  dismissNotification(show, latest.season, latest.episode)
                                }
                                className={
                                  show.isSuspended
                                    ? "text-[10px] font-black text-indigo-600 dark:text-indigo-400 hover:text-indigo-700 dark:hover:text-indigo-300 uppercase tracking-tighter"
                                    : "text-[10px] font-black text-zinc-400 hover:text-zinc-600 dark:hover:text-zinc-200 uppercase tracking-tighter"
                                }
                              >
                                Dismiss
                              </button>
                            )}
                          </div>
                          <div className="flex items-center gap-2 mt-2">
                            {latest ? (
                              <button
                                onClick={() => startWatchingNewRelease(show)}
                                disabled={!!show.isSuspended}
                                className={
                                  show.isSuspended
                                    ? "text-[10px] font-bold bg-zinc-200 dark:bg-zinc-800 text-zinc-400 dark:text-zinc-500 px-3 py-1 rounded-md cursor-not-allowed"
                                    : "text-[10px] font-bold bg-indigo-600 text-white px-3 py-1 rounded-md hover:bg-indigo-700 transition-colors"
                                }
                              >
                                Start Watching
                              </button>
                            ) : (
                              <span className="text-[8px] font-black text-zinc-500 bg-zinc-100 dark:bg-zinc-800 px-1.5 py-0.5 rounded uppercase">
                                {isActiveWatching(show) ? "Watching" : "Dismissed"}
                              </span>
                            )}
                            {!!show.isSuspended && (
                              <span className="text-[8px] font-black text-amber-600 dark:text-amber-500 bg-amber-50 dark:bg-amber-500/10 px-1.5 py-0.5 rounded uppercase border border-amber-100 dark:border-amber-500/20">
                                Source Suspended
                              </span>
                            )}
                            {!!show.isArchived && (
                              <span className="text-[8px] font-black text-zinc-500 bg-zinc-100 dark:bg-zinc-800 px-1.5 py-0.5 rounded uppercase">
                                Archived
                              </span>
                            )}
                          </div>
                        </div>
                      </motion.div>
                    );
                  })}
                </AnimatePresence>
              </div>
            </section>
          )}

          <section className="mb-10">
            <div className="sticky top-0 -mx-4 px-4 py-3 bg-zinc-50/90 dark:bg-zinc-950/90 backdrop-blur-md z-20 mb-4 border-b border-zinc-100/50 dark:border-zinc-900/50 flex items-center">
              <h2 className="text-xs uppercase tracking-[0.2em] text-zinc-400 font-black">
                Available Now
              </h2>
            </div>
            <div className="grid gap-4 px-1">
              <AnimatePresence mode="popLayout">
                {availableNow.length > 0 ? (
                  availableNow.map((show) => {
                    // lastAiredDate is a calendar date, read as local midnight.
                    const lastAired = parseCalendarDate(show.lastAiredDate);
                    const isNew =
                      !!lastAired && Date.now() - lastAired.getTime() < 7 * 24 * 60 * 60 * 1000;
                    const unwatchedCount = getUnwatchedCount(show);
                    const canWatch = isAvailableNow(show);

                    return (
                      <motion.div
                        layout
                        initial={{ opacity: 0, y: 20 }}
                        animate={{ opacity: 1, y: 0 }}
                        exit={{ opacity: 0, scale: 0.95 }}
                        key={show.id}
                        data-title-id={show.id}
                        className="scroll-mt-14 bg-white dark:bg-zinc-800 rounded-2xl p-3 shadow-sm border border-zinc-100 dark:border-zinc-700 flex gap-4 overflow-hidden"
                      >
                        <div className="w-16 h-24 bg-zinc-100 dark:bg-zinc-700 rounded-xl overflow-hidden flex-shrink-0 relative shadow-inner">
                          {show.posterUrl ? (
                            <img
                              src={show.posterUrl}
                              alt={show.title}
                              className="w-full h-full object-cover"
                              referrerPolicy="no-referrer"
                            />
                          ) : (
                            <div className="flex items-center justify-center h-full text-zinc-400 font-bold text-[10px] p-2 text-center">
                              {show.title}
                            </div>
                          )}
                          {isNew && (
                            <div className="absolute top-0 left-0 right-0 bg-indigo-600 text-white text-[8px] font-black uppercase py-0.5 text-center tracking-widest shadow-sm z-10">
                              New
                            </div>
                          )}
                        </div>

                        <div className="flex-1 min-w-0 flex flex-col justify-between py-0.5">
                          <div className="relative pr-6">
                            <div className="bg-zinc-100 dark:bg-zinc-900/50 inline-block px-1.5 py-0.5 rounded text-[8px] font-black uppercase text-zinc-500 tracking-wider mb-1">
                              {getDisplaySourceName(show.service, sources)}
                            </div>
                            <div className="flex items-center gap-2 min-w-0 mb-0.5">
                              <h3 className="font-bold text-zinc-900 dark:text-zinc-100 leading-tight truncate text-[15px]">
                                {show.title}
                              </h3>
                              <button
                                onClick={() => setShowNotesModal(show)}
                                className="p-1 text-zinc-300 hover:text-indigo-500 transition-colors"
                                title="Notes"
                                aria-label="Notes"
                              >
                                <Edit3 size={12} />
                              </button>
                            </div>
                            <div className="flex flex-wrap items-center gap-x-2 gap-y-1">
                              <button
                                onClick={() => setShowUpdateModal(show)}
                                className="-mx-1 px-1 rounded text-left text-xs text-indigo-600 dark:text-indigo-400 font-black hover:bg-indigo-50 dark:hover:bg-indigo-900/30 transition-colors"
                                title="Update Progress"
                              >
                                {(() => {
                                  const nextEpisode = getNextEpisodeString(show);
                                  return nextEpisode
                                    ? `Up Next: ${nextEpisode}`
                                    : `Last watched: ${getLastWatchedEpisodeString(show)}`;
                                })()}
                              </button>
                              <div className="flex items-center gap-2 text-[9px] text-zinc-400 font-bold uppercase tracking-tight">
                                {show.totalSeasons && (
                                  <span>
                                    {show.totalSeasons}{" "}
                                    {show.totalSeasons === 1 ? "Season" : "Seasons"}
                                  </span>
                                )}
                                {/* Nothing says what has aired, so its user does. */}
                                {canWatch && !hasAiredSeasonData(show) && (
                                  <button
                                    onClick={() =>
                                      void updateShow(show.id, { status: "caught-up" })
                                    }
                                    className="uppercase text-indigo-600 dark:text-indigo-400 hover:underline"
                                  >
                                    I'm caught up
                                  </button>
                                )}
                                {unwatchedCount !== null && unwatchedCount > 0 && (
                                  <span className="text-emerald-600 dark:text-emerald-500">
                                    • {unwatchedCount}{" "}
                                    {unwatchedCount === 1 ? "episode" : "episodes"} remaining
                                  </span>
                                )}
                              </div>
                            </div>
                          </div>

                          <div className="mt-2.5 flex gap-2">
                            <button
                              onClick={() => handleMarkWatched(show)}
                              disabled={!canWatch}
                              className="flex-1 flex items-center justify-center gap-2 bg-zinc-900 dark:bg-zinc-100 text-white dark:text-zinc-900 py-1.5 rounded-lg text-[11px] font-black shadow-sm transition-all enabled:active:scale-95 enabled:hover:bg-zinc-800 dark:enabled:hover:bg-white disabled:bg-zinc-200 dark:disabled:bg-zinc-800 disabled:text-zinc-400 dark:disabled:text-zinc-500 disabled:cursor-not-allowed"
                            >
                              <CheckCircle2 size={12} />
                              {canWatch
                                ? "Watched"
                                : show.isArchived
                                  ? "Archived"
                                  : show.status === "want-to-watch"
                                    ? "Want to Watch"
                                    : isCaughtUp(show)
                                      ? "Caught Up"
                                      : "Watched"}
                            </button>
                            {!show.isArchived && (
                              <button
                                onClick={() => toggleWatchLater(show)}
                                className={cn(
                                  "px-2.5 rounded-lg transition-all active:scale-95",
                                  show.status === "want-to-watch"
                                    ? "bg-indigo-600 text-white"
                                    : "bg-zinc-100 dark:bg-zinc-700 text-zinc-500 dark:text-zinc-300 hover:bg-zinc-200 dark:hover:bg-zinc-600",
                                )}
                                title={
                                  show.status === "want-to-watch" ? "Start Watching" : "Watch Later"
                                }
                                aria-label={
                                  show.status === "want-to-watch" ? "Start Watching" : "Watch Later"
                                }
                              >
                                <Bookmark size={14} />
                              </button>
                            )}
                          </div>
                        </div>
                      </motion.div>
                    );
                  })
                ) : searching ? (
                  // Nothing is said while New Releases above has the match.
                  newReleases.length === 0 && (
                    <SearchEmptyState
                      onClearFilter={pageFilter.isOn ? pageFilter.clear : undefined}
                    />
                  )
                ) : pageFilter.isOn ? (
                  <FilterEmptyState onClear={pageFilter.clear} />
                ) : (
                  <p className="text-sm text-zinc-400 italic text-center py-8">
                    No shows marked as currently watching.
                  </p>
                )}
              </AnimatePresence>
            </div>
          </section>
        </>
      )}

      <AnimatePresence>
        {showUpdateModal && (
          <Portal>
            <UpdateProgressModal
              show={showUpdateModal}
              isOpen={!!showUpdateModal}
              onClose={() => setShowUpdateModal(null)}
            />
          </Portal>
        )}
      </AnimatePresence>

      <AnimatePresence>
        {showNotesModal && (
          <Portal>
            <ArchiveModal
              show={showNotesModal}
              mode="review"
              onClose={() => setShowNotesModal(null)}
            />
          </Portal>
        )}
      </AnimatePresence>
    </div>
  );
}
