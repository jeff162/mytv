/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// --- Library Coordination Model ---
// Lists every title in the profile, narrowed by a state filter remembered in
// this browser (libraryGroups.ts decides which state a title is in):
// - Want to Watch, where it starts: shows not started or put aside, whether or
//   not their source is paused, and movies not yet watched.
// - Watching: shows being followed, with or without an episode to watch.
// - Suspended: watching shows on a source the user has paused.
// - Archive: what the user has finished or given up on.
// - All of them. A search covers all of them too, whichever state is open.
//
// The open state holds its layout for the visit (heldLayout.ts), so a card can
// outlive its place in the list; its actions follow the title's own state.

import { useState, useEffect, useCallback, memo, useMemo } from "react";
import { useLibrary, type AnnotatedShow } from "../lib/LibraryContext";
import {
  Bookmark,
  Trash2,
  List,
  Archive,
  Star,
  MessageCircle,
  ChevronRight,
  Edit3,
  RotateCcw,
  Search,
  Radio,
  Share2,
  Check,
  X,
  Plus,
} from "lucide-react";
import {
  cn,
  formatDate,
  hasNewContent,
  hasAiredSeasonData,
  isFullyWatched,
  getLibraryBadgeStatus,
  getCardSpecialCount,
  getLastWatchedEpisodeString,
  getNextEpisodeString,
  hasUnacknowledgedContent,
  todayCalendarDate,
} from "../lib/utils";
import { upcomingText } from "../lib/upcoming";
import { getDisplaySourceName } from "../lib/sourceGraph";
import { isMovie } from "../lib/titleIdentity";
import { movieAvailability } from "../lib/movieAvailability";
import { MediaTypeBadge } from "./MediaType";
import { movieAvailabilityText } from "./MovieWatchList";
import JustWatchCredit from "./JustWatchCredit";
import WhereToWatchModal from "./WhereToWatchModal";
import {
  groupArchivedShows,
  groupSuspendedShows,
  libraryBuckets,
  sortByTitle,
  type LibraryBucket,
} from "../lib/libraryGroups";
import { AnimatePresence, motion } from "motion/react";
import ArchiveModal from "./ArchiveModal";
import UpdateProgressModal from "./UpdateProgressModal";
import { FindShowOnTmdb } from "./FindOnTmdbModal";
import SourceManager from "./SourceManager";
import { ShareModal } from "./ShareModal";
import Portal from "./Portal";
import ProfileButton from "./ProfileButton";
import { FilterEmptyState, PageFilterButton } from "./PageFilter";
import { filterShows } from "../lib/pageFilter";
import { LetterStrip, ListControls, SearchEmptyState } from "./ListControls";
import { matchesSearch, sortTitles } from "../lib/listControls";
import { useListSort } from "../lib/useListSort";
import { isWatchingStatus } from "../lib/showStatus";
import { useWatchLater } from "../lib/useWatchLater";
import { useHeldLayout } from "../lib/useHeldLayout";
import { useScrollToTop } from "../lib/useScrollToTop";
import { usePageFilter } from "../lib/usePageFilter";
import { useTapTwice } from "../lib/useTapTwice";
import { PosterImage } from "./PosterImage";

type LibraryState = "all" | LibraryBucket;

// `tab` is the label on the state filter, where "Want to Watch" would not fit a
// 360px phone beside the other four.
const STATES: Array<{
  key: LibraryState;
  label: string;
  tab?: string;
  subtitle: string;
  empty: string;
}> = [
  {
    key: "all",
    label: "All",
    subtitle: "Everything in your library",
    empty: "Your library is empty.",
  },
  {
    key: "wantToWatch",
    label: "Want to Watch",
    tab: "To Watch",
    subtitle: "What to watch next",
    empty: "Nothing to watch next. Add a title with +.",
  },
  {
    key: "watching",
    label: "Watching",
    subtitle: "Currently watching",
    empty: "You are not watching any shows.",
  },
  {
    key: "suspended",
    label: "Suspended",
    subtitle: "Temporarily unavailable",
    empty: "No suspended shows found.",
  },
  {
    key: "archive",
    label: "Archive",
    subtitle: "Completed collection",
    empty: "Archive is empty.",
  },
];

const STATE_KEY = "mytv_library_state";

function readStoredState(): LibraryState {
  try {
    const stored = localStorage.getItem(STATE_KEY);
    return STATES.find(({ key }) => key === stored)?.key ?? "wantToWatch";
  } catch {
    return "wantToWatch";
  }
}

const isUnwatchedMovie = (show: AnnotatedShow) => isMovie(show) && !show.isArchived;

const ShowCard = memo(
  ({
    show,
    isFullyWatched,
    setShowArchiveModal,
    setArchiveMode,
    openUpdateProgress,
    onOpenProviders,
    onFindOnTmdb,
    restoreShow,
    startWatching,
    watchLater,
    deleteShow,
    onShare,
    isShareMode,
    isSelectedForShare,
  }: any) => {
    const { sources } = useLibrary();
    const confirmDelete = useTapTwice();
    const displayService = getDisplaySourceName(show.service, sources);
    // A movie's service is where it was watched, so it says nothing about one
    // not watched (unarchived): its availability line does, pause included.
    const unwatchedMovie = isUnwatchedMovie(show);
    const availability = useMemo(() => {
      if (!unwatchedMovie) return null;
      const today = todayCalendarDate();
      const { line } = movieAvailability(show.tmdbData, sources, today);
      return movieAvailabilityText(line, today);
    }, [unwatchedMovie, show.tmdbData, sources]);
    return (
      <motion.div
        layout
        data-title-id={show.id}
        className={cn(
          "scroll-mt-48 bg-white dark:bg-zinc-800 rounded-3xl overflow-hidden border shadow-sm flex items-stretch group transition-colors",
          isSelectedForShare
            ? "border-indigo-400 dark:border-indigo-500 ring-2 ring-indigo-100 dark:ring-indigo-900/40"
            : "border-zinc-100 dark:border-zinc-700 hover:border-indigo-100 dark:hover:border-indigo-900",
        )}
      >
        <div className="w-20 flex-shrink-0 bg-zinc-100 dark:bg-zinc-700 relative">
          <PosterImage
            url={show.posterUrl}
            alt={show.title}
            className="w-full h-full object-cover"
          />
          {!!show.isArchived && (
            <div className="absolute inset-0 bg-zinc-900/40 backdrop-blur-[2px] flex items-center justify-center">
              <div className="flex gap-0.5">
                {[...Array(show.rating)].map((_, i) => (
                  <Star key={i} size={8} className="fill-yellow-400 text-yellow-400" />
                ))}
              </div>
            </div>
          )}
        </div>
        {/* The badges end level with the trash icon, over the delete button's column. */}
        <div className="flex-1 flex flex-col min-w-0">
          <div className="flex justify-between items-start px-4 pt-4 pb-0.5">
            <div className="flex-1 min-w-0 pr-2">
              <h3 className="font-bold text-zinc-900 dark:text-zinc-100 text-sm truncate italic tracking-tight mb-0.5">
                {show.title}
              </h3>
              {/* A movie has no position. */}
              {isMovie(show) ? (
                <div className="flex items-center gap-1.5 min-w-0">
                  <MediaTypeBadge mediaType="movie" />
                  {availability && (
                    <button
                      onClick={() => onOpenProviders(show)}
                      className="min-w-0 text-left text-[10px] text-indigo-600 dark:text-indigo-400 font-black hover:bg-indigo-50 dark:hover:bg-indigo-900/30 px-1 rounded transition-colors"
                      title="Where to watch"
                    >
                      {availability}
                    </button>
                  )}
                  {!unwatchedMovie && displayService && (
                    <span className="text-[9px] text-zinc-400 font-black tracking-widest uppercase truncate">
                      Watched on {displayService}
                    </span>
                  )}
                </div>
              ) : (
                <div className="flex items-center gap-1.5 flex-wrap">
                  <span className="text-[9px] text-zinc-400 font-black tracking-widest uppercase truncate max-w-[100px]">
                    {displayService}
                  </span>
                  <span className="w-1 h-1 bg-zinc-200 dark:bg-zinc-700 rounded-full shrink-0" />
                  <button
                    onClick={() => openUpdateProgress(show)}
                    className="text-[10px] text-indigo-600 dark:text-indigo-400 font-black hover:bg-indigo-50 dark:hover:bg-indigo-900/30 px-1 rounded transition-colors"
                    title="Update Progress"
                  >
                    {(() => {
                      const nextEpisode = getNextEpisodeString(show);
                      return nextEpisode
                        ? `Up Next: ${nextEpisode}`
                        : `Last watched: ${getLastWatchedEpisodeString(show)}`;
                    })()}
                  </button>
                  {(() => {
                    const specials = getCardSpecialCount(show);
                    if (specials === 0) return null;
                    return (
                      <button
                        onClick={() => openUpdateProgress(show, true)}
                        className="text-[10px] text-zinc-400 font-bold hover:text-indigo-600 dark:hover:text-indigo-400 px-1 rounded transition-colors"
                      >
                        {specials} {specials === 1 ? "special" : "specials"}
                      </button>
                    );
                  })()}
                </div>
              )}
            </div>
            <div className="flex flex-col items-end gap-1">
              {(() => {
                const upcoming = upcomingText(show);
                if (!upcoming) return null;
                return (
                  <span className="text-[8px] bg-indigo-100/50 text-indigo-700 dark:bg-indigo-900/30 dark:text-indigo-300 px-1.5 py-0.5 border border-indigo-200 dark:border-indigo-800 rounded-full font-bold uppercase tracking-tighter shrink-0 mb-[1px]">
                    {upcoming}
                  </span>
                );
              })()}
              {(() => {
                const effectiveStatus = getLibraryBadgeStatus(show, hasUnacknowledgedContent(show));
                const color =
                  effectiveStatus === "new"
                    ? "bg-amber-100 text-amber-700 dark:bg-amber-900/30 dark:text-amber-400"
                    : effectiveStatus === "watching"
                      ? "bg-green-100 text-green-700 dark:bg-green-900/30 dark:text-green-400"
                      : effectiveStatus === "caught-up"
                        ? "bg-blue-100 text-blue-700 dark:bg-blue-900/30 dark:text-blue-400"
                        : effectiveStatus === "completed"
                          ? "bg-indigo-100 text-indigo-700 dark:bg-indigo-900/30 dark:text-indigo-400"
                          : "bg-zinc-100 text-zinc-700 dark:bg-zinc-800 dark:text-zinc-400";
                const label =
                  effectiveStatus === "new"
                    ? "New Episodes"
                    : effectiveStatus === "archived"
                      ? "Archived"
                      : effectiveStatus.replaceAll("-", " ");
                return (
                  <span
                    className={cn(
                      "text-[8px] px-1.5 py-0.5 rounded-full font-bold uppercase tracking-tighter shrink-0",
                      color,
                    )}
                  >
                    {label}
                  </span>
                );
              })()}
            </div>
          </div>

          <div className="flex-1 flex items-stretch">
            <div className="flex-1 min-w-0 px-4 pb-4">
              {show.lastWatchedAt && (
                <p className="text-[8px] text-zinc-400 font-medium mt-1">
                  Last watched: {formatDate(show.lastWatchedAt)}
                </p>
              )}

              {!!show.isArchived && !!show.comments && (
                <p className="text-[10px] text-zinc-500 dark:text-zinc-400 italic line-clamp-1 border-l-2 border-indigo-100 dark:border-indigo-900 pl-2">
                  "{show.comments}"
                </p>
              )}

              {unwatchedMovie && (
                <div className="mt-2">
                  <button
                    onClick={() => {
                      setArchiveMode("archive");
                      setShowArchiveModal(show);
                    }}
                    className="text-[10px] font-bold bg-indigo-600 text-white px-3 py-1 rounded-md hover:bg-indigo-700 transition-colors"
                  >
                    Watched
                  </button>
                </div>
              )}

              {!show.isArchived &&
                !unwatchedMovie &&
                (show.status === "want-to-watch" || isWatchingStatus(show.status)) && (
                  <div className="flex items-center gap-2 mt-2">
                    {/* A show said to be caught up with nothing known to have aired
                  says nothing more by itself, so its user says there is more. */}
                    {(show.status === "want-to-watch" ||
                      (show.status === "caught-up" && !hasAiredSeasonData(show))) && (
                      <button
                        onClick={() => startWatching(show)}
                        disabled={show.isSuspended}
                        className="text-[10px] font-bold bg-indigo-600 text-white px-3 py-1 rounded-md hover:bg-indigo-700 transition-colors disabled:bg-zinc-200 dark:disabled:bg-zinc-800 disabled:text-zinc-400 dark:disabled:text-zinc-500 disabled:cursor-not-allowed"
                      >
                        {show.status === "want-to-watch" ? "Start Watching" : "There's More"}
                      </button>
                    )}
                    {isWatchingStatus(show.status) && (
                      <button
                        onClick={() => watchLater(show)}
                        className="text-[10px] font-bold text-zinc-400 flex items-center gap-1 hover:text-indigo-500 transition-all w-fit"
                      >
                        <Bookmark size={10} /> Watch Later
                      </button>
                    )}
                    {show.isSuspended && show.status === "want-to-watch" && (
                      <span className="text-[8px] font-black text-amber-600 dark:text-amber-500 bg-amber-50 dark:bg-amber-500/10 px-1.5 py-0.5 rounded uppercase border border-amber-100 dark:border-amber-500/20">
                        Source Paused
                      </span>
                    )}
                  </div>
                )}

              {/* On a line of its own, because a phone has no room for it
                  beside the actions below. */}
              {show.tmdbId == null && (
                <button
                  onClick={() => onFindOnTmdb(show)}
                  className="mt-2 text-[10px] font-bold text-zinc-400 flex items-center gap-1 hover:text-indigo-500 transition-all w-fit"
                >
                  <Search size={10} /> Find on TMDB
                </button>
              )}

              {!show.isArchived ? (
                <div className="flex items-center gap-3 mt-2">
                  <button
                    onClick={() => {
                      setArchiveMode("review");
                      setShowArchiveModal(show);
                    }}
                    className="text-[10px] font-bold text-zinc-400 flex items-center gap-1 hover:text-indigo-500 transition-all w-fit"
                  >
                    <Edit3 size={10} /> Notes
                  </button>
                  {/* A movie's Watched opens the same dialog. */}
                  {!unwatchedMovie && (
                    <button
                      onClick={() => {
                        setArchiveMode("archive");
                        setShowArchiveModal(show);
                      }}
                      className="text-[10px] font-bold text-indigo-600 dark:text-indigo-400 flex items-center gap-1 hover:gap-2 transition-all w-fit"
                    >
                      {/* Names the group archiving will put the show in. */}
                      {isFullyWatched(show) ? "Archive Completed" : "Archive Early"}{" "}
                      <ChevronRight size={10} />
                    </button>
                  )}
                  <button
                    onClick={() => onShare(show.id)}
                    className={cn(
                      "text-[10px] font-bold flex items-center gap-1 transition-all w-fit ml-auto",
                      isSelectedForShare
                        ? "text-indigo-600 dark:text-indigo-400"
                        : "text-zinc-400 hover:text-indigo-600",
                    )}
                  >
                    {isSelectedForShare ? <Check size={10} /> : <Share2 size={10} />}
                    {isSelectedForShare ? "Selected" : isShareMode ? "Select" : "Share"}
                  </button>
                </div>
              ) : (
                <div className="flex items-center gap-3 mt-2">
                  <button
                    onClick={() => {
                      setArchiveMode("review");
                      setShowArchiveModal(show);
                    }}
                    className="text-[10px] font-bold text-zinc-400 flex items-center gap-1 hover:text-indigo-500 transition-all w-fit"
                  >
                    <Edit3 size={10} /> Notes
                  </button>
                  <button
                    onClick={() => restoreShow(show)}
                    className="text-[10px] font-bold text-emerald-600 dark:text-emerald-400 flex items-center gap-1 hover:gap-1.5 transition-all w-fit"
                  >
                    <RotateCcw size={10} /> Unarchive
                  </button>
                  <button
                    onClick={() => onShare(show.id)}
                    className={cn(
                      "text-[10px] font-bold flex items-center gap-1 transition-all w-fit ml-auto",
                      isSelectedForShare
                        ? "text-indigo-600 dark:text-indigo-400"
                        : "text-zinc-400 hover:text-indigo-600",
                    )}
                  >
                    {isSelectedForShare ? <Check size={10} /> : <Share2 size={10} />}
                    {isSelectedForShare ? "Selected" : isShareMode ? "Select" : "Share"}
                  </button>
                </div>
              )}
            </div>
            <button
              onClick={() => {
                if (confirmDelete.tap()) deleteShow(show.id);
              }}
              className={cn(
                "w-12 min-h-11 shrink-0 flex flex-col items-center justify-center transition-all duration-300",
                confirmDelete.armed
                  ? "bg-red-600 text-white w-20"
                  : "text-zinc-300 hover:text-red-500 hover:bg-red-50 dark:text-zinc-500 dark:hover:bg-red-500/10",
              )}
              title="Delete from history"
            >
              <Trash2 size={confirmDelete.armed ? 20 : 16} />
              {confirmDelete.armed && (
                <span className="text-[8px] font-black uppercase mt-1">Confirm</span>
              )}
            </button>
          </div>
        </div>
      </motion.div>
    );
  },
);

export default function ShowList({ onAddClick }: { onAddClick: () => void }) {
  const { shows, sources, loading, deleteShow, restore, updateShow } = useLibrary();
  const [state, setStateValue] = useState<LibraryState>(readStoredState);
  const setState = (next: LibraryState) => {
    setStateValue(next);
    try {
      localStorage.setItem(STATE_KEY, next);
    } catch {
      // Remembering the state is a convenience; it still switches.
    }
  };
  const [findingShow, setFindingShow] = useState<AnnotatedShow | null>(null);
  const [providersFor, setProvidersFor] = useState<AnnotatedShow | null>(null);
  const [showArchiveModal, setShowArchiveModal] = useState<AnnotatedShow | null>(null);
  const [archiveMode, setArchiveMode] = useState<"archive" | "review">("archive");
  const [showUpdateModal, setShowUpdateModal] = useState<AnnotatedShow | null>(null);
  const [updateAtSpecials, setUpdateAtSpecials] = useState(false);
  const openUpdateProgress = useCallback((show: AnnotatedShow, atSpecials = false) => {
    setUpdateAtSpecials(atSpecials);
    setShowUpdateModal(show);
  }, []);
  const [showShareModal, setShowShareModal] = useState(false);
  const [shareShowIds, setShareShowIds] = useState<string[]>([]);
  const [isShareMode, setIsShareMode] = useState(false);
  const [isSourceManagerOpen, setIsSourceManagerOpen] = useState(false);

  // Clean up share mode if we unmount or if we successfully share
  useEffect(() => {
    if (!showShareModal && shareShowIds.length === 0) {
      setIsShareMode(false);
    }
  }, [showShareModal, shareShowIds]);

  // Recorded as watched now, so it heads Available.
  const startWatching = useCallback(
    (show: AnnotatedShow) => updateShow(show.id, { status: "watching", lastWatchedAt: Date.now() }),
    [updateShow],
  );

  const watchLater = useWatchLater();

  const handleShareClick = useCallback(
    (id: string) => {
      if (!isShareMode) {
        setIsShareMode(true);
        setShareShowIds([id]);
      } else {
        setShareShowIds((prev) =>
          prev.includes(id) ? prev.filter((pId) => pId !== id) : [...prev, id],
        );
      }
    },
    [isShareMode],
  );

  // A search covers every state, whichever is open.
  const [search, setSearch] = useState("");
  const searching = search.trim() !== "";
  const { sort, setSort } = useListSort(state);

  // A search is read by the filter as All is, so that Type can narrow the
  // movies it finds whichever state is open (pageFilter.ts → FilterPage).
  const filterPage =
    !searching && (state === "watching" || state === "suspended") ? "libraryShows" : "library";
  const pageFilter = usePageFilter(filterPage);
  const { filter, recommenders } = pageFilter;
  const listedShows = useMemo(
    () => filterShows(shows, recommenders, filter, filterPage),
    [shows, recommenders, filter, filterPage],
  );
  // Whether Suspended is offered reads the whole library, so it does not
  // vanish while the filter hides its shows. Nor does it while it is open.
  const hasSuspended = useMemo(() => libraryBuckets(shows).suspended.length > 0, [shows]);
  const offeredStates = STATES.filter(
    ({ key }) => key !== "suspended" || hasSuspended || state === "suspended",
  );
  const { subtitle, empty } = STATES.find(({ key }) => key === state)!;

  // The groups by the rules. A group has a heading unless it is the whole
  // list, which is any sort but the standard one.
  const liveLayout = useMemo(() => {
    const group = (key: string, groupShows: AnnotatedShow[]) => ({
      key,
      ids: groupShows.map((show) => show.id),
    });
    const buckets = libraryBuckets(listedShows);
    if (searching) {
      return STATES.flatMap(({ key, label }) => {
        if (key === "all") return [];
        const found = buckets[key].filter((show) => matchesSearch(show.title, search));
        return [group(label, sortByTitle(found))];
      });
    }
    const listed = state === "all" ? listedShows : buckets[state];
    if (sort !== "standard") return [group("All", sortTitles(listed, sort, sources))];
    if (state === "suspended") {
      return groupSuspendedShows(listed, sources).map((g) => group(g.name, g.shows));
    }
    const { finishedEarly, completed } = groupArchivedShows(listed);
    return [group("Finished Early", finishedEarly), group("Completed", completed)];
  }, [state, listedShows, sources, search, searching, sort]);
  const showHeadings = searching || sort === "standard";

  // Looked up in the whole library, so a card held for the visit
  // (heldLayout.ts) is found whatever tab or filter its show now falls under.
  const showsById = useMemo(() => new Map(shows.map((show) => [show.id, show])), [shows]);
  const presentIds = useMemo(() => new Set(showsById.keys()), [showsById]);
  const groups = useHeldLayout(
    liveLayout,
    presentIds,
    `${state}|${sort}|${search.trim()}|${pageFilter.viewKey}`,
    !loading,
  ).map(({ key, ids }) => ({ name: key, shows: ids.flatMap((id) => showsById.get(id) ?? []) }));

  const listsUnwatchedMovie = groups.some((group) => group.shows.some(isUnwatchedMovie));

  const root = useScrollToTop(`${state}|${sort}|${search.trim()}|${JSON.stringify(filter)}`);

  if (loading)
    return <div className="flex justify-center p-12 text-zinc-400">Loading library...</div>;

  return (
    <div ref={root} className="p-4 pb-24">
      <header
        className={cn(
          "sticky top-0 z-40 bg-zinc-50/90 dark:bg-zinc-900/90 backdrop-blur-md pb-4 -mx-4 px-4 transition-all duration-300 -mt-4 pt-4",
          isShareMode ? "border-b border-zinc-200 dark:border-zinc-800 shadow-sm mb-6" : "mb-2",
        )}
      >
        {/* Share mode replaces only the title row. The filter, search, sort and
            states stay, so one share can pick from any of them. */}
        {isShareMode ? (
          <div className="flex-1 min-w-0 flex items-center justify-between w-full">
            <div className="flex items-center gap-3">
              <button
                onClick={() => {
                  setIsShareMode(false);
                  setShareShowIds([]);
                }}
                className="w-10 h-10 flex items-center justify-center bg-zinc-200 dark:bg-zinc-800 rounded-full text-zinc-500 hover:text-zinc-900 dark:hover:text-zinc-100 transition-colors"
                title="Cancel sharing"
              >
                <X size={18} />
              </button>
              <div>
                <h2 className="text-lg font-bold text-zinc-900 dark:text-zinc-100 tracking-tight leading-none">
                  {shareShowIds.length} Selected
                </h2>
                <p className="text-[10px] text-zinc-500 font-bold uppercase tracking-widest mt-1">
                  Share Mode
                </p>
              </div>
            </div>
            <div className="flex items-center gap-2 shrink-0">
              <PageFilterButton page={filterPage} state={pageFilter} />
              <button
                onClick={() => setShowShareModal(true)}
                disabled={shareShowIds.length === 0}
                className="px-5 py-2.5 bg-indigo-600 hover:bg-indigo-700 active:scale-95 transition-all text-white rounded-2xl text-sm font-bold shadow-sm flex items-center gap-2 disabled:opacity-50 disabled:active:scale-100"
              >
                <Share2 size={16} />
                Next
              </button>
            </div>
          </div>
        ) : (
          <div className="flex justify-between items-start gap-4">
            <div className="flex-1 min-w-0 flex items-start gap-3">
              <div className="mt-1">
                <ProfileButton />
              </div>
              <div className="flex-1 min-w-0 mt-0.5">
                <div className="flex items-center gap-2 mb-1">
                  <h1 className="text-2xl font-bold text-zinc-900 dark:text-zinc-100 italic tracking-tight truncate">
                    My Library
                  </h1>
                  <button
                    onClick={() => setIsSourceManagerOpen(true)}
                    className="p-1.5 text-zinc-400 hover:text-indigo-600 transition-colors bg-white dark:bg-zinc-800 border border-zinc-100 dark:border-zinc-700 rounded-lg shadow-sm shrink-0"
                    title="Manage Sources"
                  >
                    <Radio size={14} />
                  </button>
                </div>
                <div className="text-[10px] text-zinc-500 font-bold tracking-widest truncate pb-1">
                  {subtitle}
                </div>
              </div>
            </div>

            <div className="flex items-center gap-2 shrink-0">
              <PageFilterButton page={filterPage} state={pageFilter} />
              <button
                onClick={onAddClick}
                className="p-1.5 bg-indigo-600 text-white rounded-lg shadow-sm hover:bg-indigo-700 transition-transform active:scale-95 shrink-0"
                title="Add Title"
              >
                <Plus size={20} />
              </button>
            </div>
          </div>
        )}
        <ListControls
          search={search}
          onSearch={setSearch}
          sort={searching ? undefined : { list: state, value: sort, onChange: setSort }}
          className="mt-3"
        />
        {!searching && (
          <div
            role="tablist"
            aria-label="What to list"
            className="flex bg-zinc-100 dark:bg-zinc-800 p-1 rounded-xl mt-2"
          >
            {offeredStates.map(({ key, label, tab }) => (
              <button
                key={key}
                role="tab"
                aria-selected={state === key}
                onClick={() => setState(key)}
                // Sized to its label: five of equal width do not fit a phone.
                className={cn(
                  "flex-auto min-w-0 truncate px-1.5 py-1.5 rounded-lg text-[11px] sm:text-xs font-bold transition-all whitespace-nowrap",
                  state === key
                    ? "bg-white dark:bg-zinc-700 shadow-sm text-zinc-900 dark:text-zinc-100"
                    : "text-zinc-500",
                )}
              >
                {tab ?? label}
              </button>
            ))}
          </div>
        )}
      </header>

      <div className="space-y-4">
        {!searching && sort === "title" && (
          <LetterStrip titles={groups.flatMap((group) => group.shows)} />
        )}
        {groups.length > 0 ? (
          groups.map(({ name, shows: groupShows }) => (
            <div key={name} className="space-y-3">
              {showHeadings && (
                <div className="sticky top-0 z-10 bg-zinc-50/80 dark:bg-zinc-900/80 backdrop-blur-sm py-2 px-1">
                  <h2 className="text-[10px] font-black uppercase tracking-widest text-zinc-500 flex items-center gap-2">
                    <span className="w-4 h-[1px] bg-zinc-200 dark:bg-zinc-800" />
                    {name}
                    <span className="flex-1 h-[1px] bg-zinc-200 dark:bg-zinc-800" />
                  </h2>
                </div>
              )}
              <div className="space-y-4">
                {groupShows.map((show) => (
                  <ShowCard
                    key={show.id}
                    show={show}
                    isFullyWatched={isFullyWatched}
                    setShowArchiveModal={setShowArchiveModal}
                    setArchiveMode={setArchiveMode}
                    openUpdateProgress={openUpdateProgress}
                    onOpenProviders={setProvidersFor}
                    onFindOnTmdb={setFindingShow}
                    restoreShow={restore}
                    startWatching={startWatching}
                    watchLater={watchLater}
                    deleteShow={deleteShow}
                    onShare={handleShareClick}
                    isShareMode={isShareMode}
                    isSelectedForShare={shareShowIds.includes(show.id)}
                  />
                ))}
              </div>
            </div>
          ))
        ) : searching ? (
          <SearchEmptyState onClearFilter={pageFilter.isOn ? pageFilter.clear : undefined} />
        ) : pageFilter.isOn ? (
          <FilterEmptyState onClear={pageFilter.clear} />
        ) : (
          <div className="text-center py-20 px-6">
            {state !== "suspended" && (
              <div className="w-16 h-16 bg-zinc-50 dark:bg-zinc-800 rounded-3xl flex items-center justify-center mx-auto mb-4 border border-zinc-100 dark:border-zinc-700">
                {state === "archive" ? (
                  <Archive className="text-zinc-300" size={32} />
                ) : (
                  <List className="text-zinc-300" size={32} />
                )}
              </div>
            )}
            <p className="text-zinc-400 text-sm italic">{empty}</p>
          </div>
        )}
        {listsUnwatchedMovie && <JustWatchCredit className="text-center" />}
      </div>

      <AnimatePresence>
        {showArchiveModal && (
          <ArchiveModal
            show={showArchiveModal}
            mode={archiveMode}
            onClose={() => setShowArchiveModal(null)}
          />
        )}
        {showUpdateModal && (
          <UpdateProgressModal
            show={showUpdateModal}
            isOpen={!!showUpdateModal}
            onClose={() => setShowUpdateModal(null)}
            atSpecials={updateAtSpecials}
          />
        )}
        {findingShow && <FindShowOnTmdb show={findingShow} onClose={() => setFindingShow(null)} />}
        {providersFor && (
          <WhereToWatchModal
            heading="Where to watch"
            subheading={providersFor.title}
            tmdbData={providersFor.tmdbData}
            sources={sources}
            onClose={() => setProvidersFor(null)}
          />
        )}
        {isSourceManagerOpen && (
          <Portal>
            <SourceManager onClose={() => setIsSourceManagerOpen(false)} />
          </Portal>
        )}
        {showShareModal && (
          <ShareModal
            isOpen={showShareModal}
            onClose={() => {
              setShowShareModal(false);
              setIsShareMode(false);
              setShareShowIds([]);
            }}
            // Back returns to share mode with the picks kept, to add more.
            // Picks emptied in the sheet end share mode (see the effect above).
            onBack={(showIds) => {
              setShowShareModal(false);
              setShareShowIds(showIds);
            }}
            initialShowIds={shareShowIds}
          />
        )}
      </AnimatePresence>
    </div>
  );
}
