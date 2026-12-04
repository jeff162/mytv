/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// --- Watch Now ---
// The shows the user is watching, and the movies not yet watched, under one
// row of tabs remembered on this browser (watchNowSections.ts decides what
// is listed):
// - Available: shows with an episode to watch. New Releases is above them:
//   shows not being followed here, archived or on a paused source, with
//   something new, until dismissed.
// - Caught Up: shows with nothing to watch yet, grouped by what they wait for.
// - Movies: MovieWatchList, because a movie has no episodes to step through.
//
// Only the open tab is laid out and held for the visit (heldLayout.ts), so a
// show finished on Available stays there, and moves once a tab is chosen.

import { useState, useEffect, useMemo } from "react";
import { useLibrary, type AnnotatedShow } from "../lib/LibraryContext";
import { useToast } from "../lib/ToastContext";
import { Plus } from "lucide-react";
import { motion, AnimatePresence } from "motion/react";
import { getNewReleaseBadge, getSeasonLabel, todayCalendarDate } from "../lib/utils";
import {
  caughtUpGroups,
  isActiveWatching,
  newReleaseEpisode,
  watchNowSections,
} from "../lib/watchNowSections";
import { useHeldLayout } from "../lib/useHeldLayout";
import { useScrollToTop } from "../lib/useScrollToTop";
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
import WatchNowShowCard from "./WatchNowShowCard";
import { LetterStrip, ListControls, SearchEmptyState } from "./ListControls";
import { matchesSearch, SORT_CHOICES, sortTitles } from "../lib/listControls";
import { useListSort } from "../lib/useListSort";

const VIEWS = [
  { key: "available", label: "Available" },
  { key: "caughtUp", label: "Caught Up" },
  { key: "movies", label: "Movies" },
] as const;

type WatchNowView = (typeof VIEWS)[number]["key"];

const GROUP_TITLES: Record<string, string> = {
  coming: "Coming",
  noDate: "No date yet",
  ended: "Ended",
};

const VIEW_KEY = "mytv_watch_now_view";

function readStoredView(): WatchNowView {
  try {
    const stored = localStorage.getItem(VIEW_KEY);
    return VIEWS.find(({ key }) => key === stored)?.key ?? "available";
  } catch {
    return "available";
  }
}

export default function WatchNow({ onAddClick }: { onAddClick: () => void }) {
  const { shows, sources, loading, refreshIfDue, markWatched, updateShow, dismissNotification } =
    useLibrary();
  const toast = useToast();
  const [showUpdateModal, setShowUpdateModal] = useState<AnnotatedShow | null>(null);
  const [updateAtSpecials, setUpdateAtSpecials] = useState(false);
  const openUpdateProgress = (show: AnnotatedShow, atSpecials = false) => {
    setUpdateAtSpecials(atSpecials);
    setShowUpdateModal(show);
  };
  const [dialog, setDialog] = useState<{ show: AnnotatedShow; mode: "archive" | "review" } | null>(
    null,
  );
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

  // Recorded as watched now, so it heads Available.
  const startWatching = (show: AnnotatedShow) =>
    void updateShow(show.id, { status: "watching", lastWatchedAt: Date.now() });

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
  const sortList = view === "caughtUp" ? "caughtUp" : "watchNow";
  const { sort, setSort } = useListSort(sortList);
  const listedShows = useMemo(
    () =>
      filterShows(shows, recommenders, filter, "watchNow").filter((show) =>
        matchesSearch(show.title, search),
      ),
    [shows, recommenders, filter, search],
  );
  // Choosing what to list starts a new visit.
  const viewKey = `${sort}|${search.trim()}|${pageFilter.viewKey}`;
  const today = todayCalendarDate();
  const liveLayout = useMemo(() => {
    const ids = (list: AnnotatedShow[]) => list.map((show) => show.id);
    if (view === "movies") return [];
    if (view === "caughtUp") {
      const groups = caughtUpGroups(listedShows, today);
      if (sort === "standard")
        return Object.entries(groups).map(([key, list]) => ({ key, ids: ids(list) }));
      return [{ key: "list", ids: ids(sortTitles(Object.values(groups).flat(), sort, sources)) }];
    }
    const sections = watchNowSections(listedShows);
    // Last watched is the rule's own order, which counts a show never
    // watched from when it was added.
    const available =
      sort === SORT_CHOICES.watchNow[0]
        ? sections.availableNow
        : sortTitles(sections.availableNow, sort, sources);
    return [
      { key: "newReleases", ids: ids(sections.newReleases) },
      { key: "list", ids: ids(available) },
    ];
  }, [view, listedShows, sort, sources, today]);
  // Looked up in the whole library, so an edit that takes a show out of the
  // page filter leaves its card in place.
  const showsById = useMemo(() => new Map(shows.map((show) => [show.id, show])), [shows]);
  const presentIds = useMemo(() => new Set(showsById.keys()), [showsById]);
  const layout = useHeldLayout(liveLayout, presentIds, `${view}|${viewKey}`, !loading);
  const sections = layout.map(({ key, ids }) => ({
    key,
    title: GROUP_TITLES[key],
    shows: ids.flatMap((id) => showsById.get(id) ?? []),
  }));
  const newReleases = sections.find(({ key }) => key === "newReleases")?.shows ?? [];
  const listGroups = sections.filter(({ key }) => key !== "newReleases");
  const listedCards = listGroups.flatMap((group) => group.shows);
  const root = useScrollToTop(`${view}|${sort}|${search.trim()}|${JSON.stringify(filter)}`);

  if (loading) return <div className="flex justify-center p-12 text-zinc-400">Loading...</div>;

  return (
    <div ref={root} className="p-4 pb-24">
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
        sort={view === "movies" ? undefined : { list: sortList, value: sort, onChange: setSort }}
        className="-mt-2 mb-4"
      />

      <div
        role="tablist"
        aria-label="What to list"
        className="flex bg-zinc-100 dark:bg-zinc-800 p-1 rounded-xl mb-4"
      >
        {VIEWS.map(({ key: option, label }) => (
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
            {label}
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
          {sort === "title" && <LetterStrip titles={listedCards} />}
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
                                      : badge.type === "special"
                                        ? "New special"
                                        : `${badge.count} new ${badge.count === 1 ? "episode" : "episodes"}`}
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

          {listGroups.map(({ key, title, shows: listed }) => (
            <section key={key} className={title ? "mb-10" : "mb-10 pt-1"}>
              {title && (
                <div className="sticky top-0 -mx-4 px-4 py-3 bg-zinc-50/90 dark:bg-zinc-950/90 backdrop-blur-md z-20 mb-4 border-b border-zinc-100/50 dark:border-zinc-900/50">
                  <h2 className="text-xs uppercase tracking-[0.2em] text-zinc-400 font-black">
                    {title}
                  </h2>
                </div>
              )}
              <div className="grid gap-4 px-1">
                <AnimatePresence mode="popLayout">
                  {listed.map((show) => (
                    <WatchNowShowCard
                      key={show.id}
                      show={show}
                      sources={sources}
                      tab={view}
                      onWatched={() => handleMarkWatched(show)}
                      onArchive={() => setDialog({ show, mode: "archive" })}
                      onThereIsMore={() => startWatching(show)}
                      onCaughtUp={() => void updateShow(show.id, { status: "caught-up" })}
                      onWatchLater={() => toggleWatchLater(show)}
                      onNotes={() => setDialog({ show, mode: "review" })}
                      onUpdateProgress={() => openUpdateProgress(show)}
                      onSpecials={() => openUpdateProgress(show, true)}
                    />
                  ))}
                </AnimatePresence>
              </div>
            </section>
          ))}
          {listedCards.length === 0 &&
            (searching ? (
              // Nothing is said while New Releases above has the match.
              newReleases.length === 0 && (
                <SearchEmptyState onClearFilter={pageFilter.isOn ? pageFilter.clear : undefined} />
              )
            ) : pageFilter.isOn ? (
              <FilterEmptyState onClear={pageFilter.clear} />
            ) : (
              <p className="text-sm text-zinc-400 italic text-center py-8">
                {view === "available" ? "Nothing to watch right now." : "No caught-up shows."}
              </p>
            ))}
        </>
      )}

      <AnimatePresence>
        {showUpdateModal && (
          <Portal>
            <UpdateProgressModal
              show={showUpdateModal}
              isOpen={!!showUpdateModal}
              onClose={() => setShowUpdateModal(null)}
              atSpecials={updateAtSpecials}
            />
          </Portal>
        )}
      </AnimatePresence>

      <AnimatePresence>
        {dialog && (
          <Portal>
            <ArchiveModal show={dialog.show} mode={dialog.mode} onClose={() => setDialog(null)} />
          </Portal>
        )}
      </AnimatePresence>
    </div>
  );
}
