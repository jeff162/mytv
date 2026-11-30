/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// --- Library Coordination Model ---
// Filters the global list into three primary buckets based on status and Source state:
// 1. Active: Default state. Shows user is watching or planning to watch.
// 2. Suspended: Shows attached to a streaming service (Source) that the user
//    has temporarily marked as inactive (e.g., cancelled subscription).
// 3. Archived: Shows the user has manually retired (finished or abandoned).
//
// The open tab holds its layout for the visit (heldLayout.ts), so a card can
// outlive its place in the tab; its actions follow the show's own state.

import { useState, useEffect, useCallback, memo, useMemo } from "react";
import { useLibrary, type AnnotatedShow } from "../lib/LibraryContext";
import {
  Trash2,
  List,
  Archive,
  Star,
  MessageCircle,
  ChevronRight,
  Edit3,
  RotateCcw,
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
  isFullyWatched,
  getLibraryBadgeStatus,
  getLastWatchedEpisodeString,
  getNextEpisodeString,
  getUpcomingSeason,
  hasUnacknowledgedContent,
  getSeasonLabel,
} from "../lib/utils";
import { getDisplaySourceName } from "../lib/sourceGraph";
import { isMovie } from "../lib/titleIdentity";
import { MediaTypeBadge } from "./MediaType";
import {
  groupArchivedShows,
  groupSuspendedShows,
  libraryBuckets,
  sortByTitle,
} from "../lib/libraryGroups";
import { AnimatePresence, motion } from "motion/react";
import ArchiveModal from "./ArchiveModal";
import UpdateProgressModal from "./UpdateProgressModal";
import SourceManager from "./SourceManager";
import { ShareModal } from "./ShareModal";
import Portal from "./Portal";
import ProfileButton from "./ProfileButton";
import { FilterEmptyState, PageFilterButton } from "./PageFilter";
import { filterShows } from "../lib/pageFilter";
import { useHeldLayout } from "../lib/useHeldLayout";
import { usePageFilter } from "../lib/usePageFilter";

const ShowCard = memo(
  ({
    show,
    isFullyWatched,
    setShowArchiveModal,
    setArchiveMode,
    setShowUpdateModal,
    restoreShow,
    deleteShow,
    deletingId,
    setDeletingId,
    onShare,
    isShareMode,
    isSelectedForShare,
  }: any) => {
    const { sources } = useLibrary();
    const displayService = getDisplaySourceName(show.service, sources);
    return (
      <motion.div
        layout
        className={cn(
          "bg-white dark:bg-zinc-800 rounded-3xl overflow-hidden border shadow-sm flex items-stretch group transition-colors",
          isSelectedForShare
            ? "border-indigo-400 dark:border-indigo-500 ring-2 ring-indigo-100 dark:ring-indigo-900/40"
            : "border-zinc-100 dark:border-zinc-700 hover:border-indigo-100 dark:hover:border-indigo-900",
        )}
      >
        <div className="w-20 flex-shrink-0 bg-zinc-100 dark:bg-zinc-700 relative">
          {show.posterUrl && (
            <img
              src={show.posterUrl}
              className="w-full h-full object-cover"
              referrerPolicy="no-referrer"
              alt={show.title}
            />
          )}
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
        <div className="flex-1 p-4 flex flex-col justify-center min-w-0">
          <div className="flex justify-between items-start mb-0.5">
            <div className="flex-1 min-w-0 pr-2">
              <h3 className="font-bold text-zinc-900 dark:text-zinc-100 text-sm truncate italic tracking-tight mb-0.5">
                {show.title}
              </h3>
              {/* A movie is only here once watched (in the archive): it has
                  no position, and its service is where it was watched. */}
              {isMovie(show) ? (
                <div className="flex items-center gap-1.5 min-w-0">
                  <MediaTypeBadge mediaType="movie" />
                  {displayService && (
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
                    onClick={() => setShowUpdateModal(show)}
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
                </div>
              )}
            </div>
            <div className="flex flex-col items-end gap-1">
              {(() => {
                const upcoming = getUpcomingSeason(show);
                if (!upcoming) return null;
                return (
                  <span className="text-[8px] bg-indigo-100/50 text-indigo-700 dark:bg-indigo-900/30 dark:text-indigo-300 px-1.5 py-0.5 border border-indigo-200 dark:border-indigo-800 rounded-full font-bold uppercase tracking-tighter shrink-0 mb-[1px]">
                    {getSeasonLabel(show.tmdbData, upcoming.seasonNumber)}{" "}
                    {upcoming.status === "scheduled" && upcoming.airDate
                      ? `Coming ${formatDate(upcoming.airDate)}`
                      : "Announced"}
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
                      : effectiveStatus.replace("-", " ");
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
            if (deletingId === show.id) {
              deleteShow(show.id);
              setDeletingId(null);
            } else {
              setDeletingId(show.id);
              setTimeout(() => setDeletingId(null), 3000);
            }
          }}
          className={cn(
            "w-12 flex flex-col items-center justify-center transition-all duration-300",
            deletingId === show.id
              ? "bg-red-600 text-white w-20"
              : "text-zinc-300 hover:text-red-500 hover:bg-red-50 dark:text-zinc-500 dark:hover:bg-red-500/10",
          )}
          title="Delete from history"
        >
          <Trash2 size={deletingId === show.id ? 20 : 16} />
          {deletingId === show.id && (
            <span className="text-[8px] font-black uppercase mt-1">Confirm</span>
          )}
        </button>
      </motion.div>
    );
  },
);

export default function ShowList({ onAddClick }: { onAddClick: () => void }) {
  const { shows, sources, loading, deleteShow, restore } = useLibrary();
  const [activeTab, setActiveTab] = useState<"active" | "archived" | "suspended">("active");
  const [filterNewOnly, setFilterNewOnly] = useState(false);
  const [showArchiveModal, setShowArchiveModal] = useState<AnnotatedShow | null>(null);
  const [archiveMode, setArchiveMode] = useState<"archive" | "review">("archive");
  const [showUpdateModal, setShowUpdateModal] = useState<AnnotatedShow | null>(null);
  const [showShareModal, setShowShareModal] = useState(false);
  const [shareShowIds, setShareShowIds] = useState<string[]>([]);
  const [isShareMode, setIsShareMode] = useState(false);
  const [isSourceManagerOpen, setIsSourceManagerOpen] = useState(false);
  const [deletingId, setDeletingId] = useState<string | null>(null);

  // Clean up share mode if we unmount or if we successfully share
  useEffect(() => {
    if (!showShareModal && shareShowIds.length === 0) {
      setIsShareMode(false);
    }
  }, [showShareModal, shareShowIds]);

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

  // The Archive is its own page to the filter, because it alone holds
  // movies and reads the Type group (pageFilter.ts → FilterPage).
  const filterPage = activeTab === "archived" ? "archive" : "library";
  const pageFilter = usePageFilter(filterPage);
  const { filter, recommenders } = pageFilter;
  // The tabs, their counts and the lists all show only what the filter
  // keeps; only whether the Suspended tab is offered reads the whole library,
  // so the tab does not vanish while the filter hides its shows.
  const { active: activeShows, suspended: suspendedShows } = useMemo(
    () => libraryBuckets(filterShows(shows, recommenders, filter, "library")),
    [shows, recommenders, filter],
  );
  const archivedShows = useMemo(
    () => libraryBuckets(filterShows(shows, recommenders, filter, "archive")).archived,
    [shows, recommenders, filter],
  );
  const hasSuspended = useMemo(() => libraryBuckets(shows).suspended.length > 0, [shows]);

  // The open tab's groups by the rules; Active is one group.
  const liveLayout = useMemo(() => {
    const tabShows = { active: activeShows, suspended: suspendedShows, archived: archivedShows }[
      activeTab
    ];
    const listed = filterNewOnly ? tabShows.filter(hasUnacknowledgedContent) : tabShows;
    const group = (key: string, groupShows: AnnotatedShow[]) => ({
      key,
      ids: groupShows.map((show) => show.id),
    });
    if (activeTab === "suspended") {
      return groupSuspendedShows(listed, sources).map((g) => group(g.name, g.shows));
    }
    if (activeTab === "archived") {
      const { finishedEarly, completed } = groupArchivedShows(listed);
      return [group("Finished Early", finishedEarly), group("Completed", completed)];
    }
    return [group("Active", sortByTitle(listed))];
  }, [activeTab, filterNewOnly, activeShows, suspendedShows, archivedShows, sources]);

  // Looked up in the whole library, so a card held for the visit
  // (heldLayout.ts) is found whatever tab or filter its show now falls under.
  const showsById = useMemo(() => new Map(shows.map((show) => [show.id, show])), [shows]);
  const presentIds = useMemo(() => new Set(showsById.keys()), [showsById]);
  const groups = useHeldLayout(
    liveLayout,
    presentIds,
    `${activeTab}|${filterNewOnly}|${pageFilter.viewKey}`,
    !loading,
  ).map(({ key, ids }) => ({ name: key, shows: ids.flatMap((id) => showsById.get(id) ?? []) }));
  const listedActive = activeTab === "active" ? groups.flatMap((group) => group.shows) : [];

  const getNewCount = (showsList: any[]) => {
    return showsList.filter((s) => hasUnacknowledgedContent(s)).length;
  };

  const activeNewCount = useMemo(() => getNewCount(activeShows), [activeShows]);
  const archivedNewCount = useMemo(() => getNewCount(archivedShows), [archivedShows]);
  const suspendedNewCount = useMemo(() => getNewCount(suspendedShows), [suspendedShows]);

  if (loading)
    return <div className="flex justify-center p-12 text-zinc-400">Loading library...</div>;

  return (
    <div className="p-4 pb-24">
      <header
        className={cn(
          "sticky top-0 z-40 bg-zinc-50/90 dark:bg-zinc-900/90 backdrop-blur-md pb-6 -mx-4 px-4 flex justify-between items-start gap-4 transition-all duration-300 -mt-4 pt-4",
          isShareMode
            ? "border-b border-zinc-200 dark:border-zinc-800 items-center shadow-sm py-4 mb-6"
            : "mb-6",
        )}
      >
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
            <button
              onClick={() => setShowShareModal(true)}
              disabled={shareShowIds.length === 0}
              className="px-5 py-2.5 bg-indigo-600 hover:bg-indigo-700 active:scale-95 transition-all text-white rounded-2xl text-sm font-bold shadow-sm flex items-center gap-2 disabled:opacity-50 disabled:active:scale-100"
            >
              <Share2 size={16} />
              Next
            </button>
          </div>
        ) : (
          <>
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
                  {activeTab === "active"
                    ? "Currently tracking"
                    : activeTab === "archived"
                      ? "Completed collection"
                      : "Temporarily unavailable"}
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
          </>
        )}
      </header>

      {!isShareMode && (
        <div className="flex bg-zinc-100 dark:bg-zinc-800 p-1 rounded-xl mb-4 overflow-x-auto">
          <button
            onClick={() => {
              if (activeTab === "active" && activeNewCount > 0) setFilterNewOnly(!filterNewOnly);
              else {
                setActiveTab("active");
                setFilterNewOnly(false);
              }
            }}
            className={cn(
              "flex-1 px-3 py-1.5 rounded-lg text-xs font-bold transition-all flex items-center justify-center gap-2 whitespace-nowrap",
              activeTab === "active"
                ? filterNewOnly
                  ? "bg-emerald-600 text-white shadow-sm"
                  : "bg-white dark:bg-zinc-700 shadow-sm text-zinc-900 dark:text-zinc-100"
                : "text-zinc-500",
              activeNewCount > 0 &&
                activeTab !== "active" &&
                "text-emerald-600 dark:text-emerald-400 bg-emerald-50 dark:bg-emerald-900/20",
            )}
          >
            Active
            {activeNewCount > 0 && (
              <span
                className={cn(
                  "w-4 h-4 flex items-center justify-center rounded-full text-[8px] font-black",
                  activeTab === "active"
                    ? filterNewOnly
                      ? "bg-white text-emerald-600"
                      : "bg-indigo-600 text-white"
                    : "bg-emerald-600 dark:bg-emerald-500 text-white",
                )}
              >
                {activeNewCount}
              </span>
            )}
          </button>
          {hasSuspended && (
            <button
              onClick={() => {
                if (activeTab === "suspended" && suspendedNewCount > 0)
                  setFilterNewOnly(!filterNewOnly);
                else {
                  setActiveTab("suspended");
                  setFilterNewOnly(false);
                }
              }}
              className={cn(
                "flex-1 px-3 py-1.5 rounded-lg text-xs font-bold transition-all flex items-center justify-center gap-2 whitespace-nowrap",
                activeTab === "suspended"
                  ? filterNewOnly
                    ? "bg-emerald-600 text-white shadow-sm"
                    : "bg-white dark:bg-zinc-700 shadow-sm text-zinc-900 dark:text-zinc-100"
                  : "text-zinc-500",
                suspendedNewCount > 0 &&
                  activeTab !== "suspended" &&
                  "text-emerald-600 dark:text-emerald-400 bg-emerald-50 dark:bg-emerald-900/20",
              )}
            >
              Suspended
              {suspendedNewCount > 0 && (
                <span
                  className={cn(
                    "w-4 h-4 flex items-center justify-center rounded-full text-[8px] font-black",
                    activeTab === "suspended"
                      ? filterNewOnly
                        ? "bg-white text-emerald-600"
                        : "bg-indigo-600 text-white"
                      : "bg-emerald-600 dark:bg-emerald-500 text-white",
                  )}
                >
                  {suspendedNewCount}
                </span>
              )}
            </button>
          )}
          <button
            onClick={() => {
              if (activeTab === "archived" && archivedNewCount > 0)
                setFilterNewOnly(!filterNewOnly);
              else {
                setActiveTab("archived");
                setFilterNewOnly(false);
              }
            }}
            className={cn(
              "flex-1 px-3 py-1.5 rounded-lg text-xs font-bold transition-all flex items-center justify-center gap-2 whitespace-nowrap",
              activeTab === "archived"
                ? filterNewOnly
                  ? "bg-emerald-600 text-white shadow-sm"
                  : "bg-white dark:bg-zinc-700 shadow-sm text-zinc-900 dark:text-zinc-100"
                : "text-zinc-500",
              archivedNewCount > 0 &&
                activeTab !== "archived" &&
                "text-emerald-600 dark:text-emerald-400 bg-emerald-50 dark:bg-emerald-900/20",
            )}
          >
            Archive
            {archivedNewCount > 0 && (
              <span
                className={cn(
                  "w-4 h-4 flex items-center justify-center rounded-full text-[8px] font-black",
                  activeTab === "archived"
                    ? filterNewOnly
                      ? "bg-white text-emerald-600"
                      : "bg-indigo-600 text-white"
                    : "bg-emerald-600 dark:bg-emerald-500 text-white",
                )}
              >
                {archivedNewCount}
              </span>
            )}
          </button>
        </div>
      )}

      <div className="space-y-4">
        {activeTab === "suspended" ? (
          groups.length > 0 ? (
            groups.map(({ name: service, shows: groupShows }) => (
              <div key={service} className="space-y-3">
                <div className="sticky top-0 z-10 bg-zinc-50/80 dark:bg-zinc-900/80 backdrop-blur-sm py-2 px-1">
                  <h2 className="text-[10px] font-black uppercase tracking-widest text-zinc-500 flex items-center gap-2">
                    <span className="w-4 h-[1px] bg-zinc-200 dark:bg-zinc-800" />
                    {service}
                    <span className="flex-1 h-[1px] bg-zinc-200 dark:bg-zinc-800" />
                  </h2>
                </div>
                <div className="space-y-4">
                  {groupShows.map((show: any) => (
                    <ShowCard
                      key={show.id}
                      show={show}
                      isFullyWatched={isFullyWatched}
                      setShowArchiveModal={setShowArchiveModal}
                      setArchiveMode={setArchiveMode}
                      setShowUpdateModal={setShowUpdateModal}
                      restoreShow={restore}
                      deleteShow={deleteShow}
                      deletingId={deletingId}
                      setDeletingId={setDeletingId}
                      onShare={handleShareClick}
                      isShareMode={isShareMode}
                      isSelectedForShare={shareShowIds.includes(show.id)}
                    />
                  ))}
                </div>
              </div>
            ))
          ) : pageFilter.isOn ? (
            <FilterEmptyState onClear={pageFilter.clear} />
          ) : (
            <div className="text-center py-20 px-6">
              <p className="text-zinc-400 text-sm italic">No suspended shows found.</p>
            </div>
          )
        ) : activeTab === "archived" ? (
          groups.length > 0 ? (
            groups.map(({ name: groupName, shows: groupShows }) => {
              return (
                <div key={groupName} className="space-y-3">
                  <div className="sticky top-0 z-10 bg-zinc-50/80 dark:bg-zinc-900/80 backdrop-blur-sm py-2 px-1">
                    <h2 className="text-[10px] font-black uppercase tracking-widest text-zinc-500 flex items-center gap-2">
                      <span className="w-4 h-[1px] bg-zinc-200 dark:bg-zinc-800" />
                      {groupName}
                      <span className="flex-1 h-[1px] bg-zinc-200 dark:bg-zinc-800" />
                    </h2>
                  </div>
                  <div className="space-y-4">
                    {groupShows.map((show: any) => (
                      <ShowCard
                        key={show.id}
                        show={show}
                        isFullyWatched={isFullyWatched}
                        setShowArchiveModal={setShowArchiveModal}
                        setArchiveMode={setArchiveMode}
                        setShowUpdateModal={setShowUpdateModal}
                        restoreShow={restore}
                        deleteShow={deleteShow}
                        deletingId={deletingId}
                        setDeletingId={setDeletingId}
                        onShare={handleShareClick}
                        isShareMode={isShareMode}
                        isSelectedForShare={shareShowIds.includes(show.id)}
                      />
                    ))}
                  </div>
                </div>
              );
            })
          ) : pageFilter.isOn ? (
            <FilterEmptyState onClear={pageFilter.clear} />
          ) : (
            <div className="text-center py-20 px-6">
              <div className="w-16 h-16 bg-zinc-50 dark:bg-zinc-800 rounded-3xl flex items-center justify-center mx-auto mb-4 border border-zinc-100 dark:border-zinc-700">
                <Archive className="text-zinc-300" size={32} />
              </div>
              <p className="text-zinc-400 text-sm italic">Archive is empty.</p>
            </div>
          )
        ) : listedActive.length > 0 ? (
          listedActive.map((show) => (
            <ShowCard
              key={show.id}
              show={show}
              isFullyWatched={isFullyWatched}
              setShowArchiveModal={setShowArchiveModal}
              setArchiveMode={setArchiveMode}
              setShowUpdateModal={setShowUpdateModal}
              restoreShow={restore}
              deleteShow={deleteShow}
              deletingId={deletingId}
              setDeletingId={setDeletingId}
              onShare={handleShareClick}
              isShareMode={isShareMode}
              isSelectedForShare={shareShowIds.includes(show.id)}
            />
          ))
        ) : pageFilter.isOn ? (
          <FilterEmptyState onClear={pageFilter.clear} />
        ) : (
          <div className="text-center py-20 px-6">
            <div className="w-16 h-16 bg-zinc-50 dark:bg-zinc-800 rounded-3xl flex items-center justify-center mx-auto mb-4 border border-zinc-100 dark:border-zinc-700">
              {activeTab === "active" ? (
                <List className="text-zinc-300" size={32} />
              ) : (
                <Archive className="text-zinc-300" size={32} />
              )}
            </div>
            <p className="text-zinc-400 text-sm italic">
              {activeTab === "active" ? "Watchlist is empty." : "Archive is empty."}
            </p>
          </div>
        )}
      </div>

      <AnimatePresence>
        {showArchiveModal && (
          <Portal>
            <ArchiveModal
              show={showArchiveModal}
              mode={archiveMode}
              onClose={() => setShowArchiveModal(null)}
            />
          </Portal>
        )}
        {showUpdateModal && (
          <Portal>
            <UpdateProgressModal
              show={showUpdateModal}
              isOpen={!!showUpdateModal}
              onClose={() => setShowUpdateModal(null)}
            />
          </Portal>
        )}
        {isSourceManagerOpen && (
          <Portal>
            <SourceManager onClose={() => setIsSourceManagerOpen(false)} />
          </Portal>
        )}
        {showShareModal && (
          <Portal>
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
          </Portal>
        )}
      </AnimatePresence>
    </div>
  );
}
