/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// --- Watch Now show card ---
// The card of a show on Watch Now's Available and Caught Up tabs. It shows
// the show's current state, because lists hold their layout for the visit
// (heldLayout.ts) and a card can outlive its place in the rules.
// - The wide button marks the next episode watched whenever there is one.
// - With nothing to watch, only the Caught Up tab offers Archive (an ended
//   show) or There's More (one with nothing known to have aired). On
//   Available either would land under a finger still tapping Watched.

import { forwardRef } from "react";
import { Archive, Bookmark, CheckCircle2, Edit3, RotateCcw } from "lucide-react";
import { motion } from "motion/react";
import type { AnnotatedShow } from "../lib/LibraryContext";
import { getDisplaySourceName } from "../lib/sourceGraph";
import type { Source } from "../lib/types";
import {
  cn,
  getCardSpecialCount,
  getLastWatchedEpisodeString,
  getNextEpisodeString,
  getRemainingCount,
  hasAiredSeasonData,
  isCaughtUp,
  parseCalendarDate,
} from "../lib/utils";
import { upcomingText } from "../lib/upcoming";
import { caughtUpGroup, isAvailableNow, isWaiting } from "../lib/watchNowSections";

interface WatchNowShowCardProps {
  show: AnnotatedShow;
  sources: Source[];
  tab: "available" | "caughtUp";
  onWatched: () => void;
  onArchive: () => void;
  onThereIsMore: () => void;
  onCaughtUp: () => void;
  // Puts the show aside, or back to watching when it is.
  onWatchLater: () => void;
  onNotes: () => void;
  onUpdateProgress: () => void;
  // Update Progress at the specials.
  onSpecials: () => void;
}

// The ref is for AnimatePresence, whose popLayout measures the card.
const WatchNowShowCard = forwardRef<HTMLDivElement, WatchNowShowCardProps>(
  function WatchNowShowCard(
    {
      show,
      sources,
      tab,
      onWatched,
      onArchive,
      onThereIsMore,
      onCaughtUp,
      onWatchLater,
      onNotes,
      onUpdateProgress,
      onSpecials,
    },
    ref,
  ) {
    const canWatch = isAvailableNow(show);
    const caughtUp = isCaughtUp(show);
    const waiting = isWaiting(show);
    // lastAiredDate is a calendar date, read as local midnight.
    const lastAired = parseCalendarDate(show.lastAiredDate);
    const isNew =
      !caughtUp && !!lastAired && Date.now() - lastAired.getTime() < 7 * 24 * 60 * 60 * 1000;
    const unwatchedCount = getRemainingCount(show);
    const specials = getCardSpecialCount(show);
    const upcoming = waiting ? upcomingText(show) : null;
    // A next episode can be known before it airs, or only assumed with nothing
    // known to have aired, so a caught-up show names the last one watched.
    const nextEpisode = caughtUp ? null : getNextEpisodeString(show);
    const progress = nextEpisode
      ? `Up Next: ${nextEpisode}`
      : `Last watched: ${getLastWatchedEpisodeString(show)}`;

    const action = ((): { label: string; Icon: typeof CheckCircle2; onClick?: () => void } => {
      if (canWatch) return { label: "Watched", Icon: CheckCircle2, onClick: onWatched };
      if (show.isArchived) return { label: "Archived", Icon: CheckCircle2 };
      if (show.status === "want-to-watch") return { label: "Want to Watch", Icon: CheckCircle2 };
      if (waiting && tab === "caughtUp") {
        if (!hasAiredSeasonData(show))
          return { label: "There's More", Icon: RotateCcw, onClick: onThereIsMore };
        if (caughtUpGroup(show) === "ended")
          return { label: "Archive", Icon: Archive, onClick: onArchive };
      }
      return { label: caughtUp ? "Caught Up" : "Watched", Icon: CheckCircle2 };
    })();

    return (
      <motion.div
        ref={ref}
        layout
        initial={{ opacity: 0, y: 20 }}
        animate={{ opacity: 1, y: 0 }}
        exit={{ opacity: 0, scale: 0.95 }}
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
                onClick={onNotes}
                className="p-1 text-zinc-300 hover:text-indigo-500 transition-colors"
                title="Notes"
                aria-label="Notes"
              >
                <Edit3 size={12} />
              </button>
            </div>
            <div className="flex flex-wrap items-center gap-x-2 gap-y-1">
              <button
                onClick={onUpdateProgress}
                className="-mx-1 px-1 rounded text-left text-xs text-indigo-600 dark:text-indigo-400 font-black hover:bg-indigo-50 dark:hover:bg-indigo-900/30 transition-colors"
                title="Update Progress"
              >
                {progress}
              </button>
              <div className="flex items-center gap-2 text-[9px] text-zinc-400 font-bold uppercase tracking-tight">
                {show.totalSeasons && (
                  <span>
                    {show.totalSeasons} {show.totalSeasons === 1 ? "Season" : "Seasons"}
                  </span>
                )}
                {upcoming && <span>{upcoming}</span>}
                {/* Nothing says what has aired, so its user does. */}
                {canWatch && !hasAiredSeasonData(show) && (
                  <button
                    onClick={onCaughtUp}
                    className="uppercase text-indigo-600 dark:text-indigo-400 hover:underline"
                  >
                    I'm caught up
                  </button>
                )}
                {unwatchedCount !== null && unwatchedCount > 0 && (
                  <span className="text-emerald-600 dark:text-emerald-500">
                    • {unwatchedCount} {unwatchedCount === 1 ? "episode" : "episodes"} remaining
                  </span>
                )}
                {specials > 0 && (
                  <button
                    onClick={onSpecials}
                    className="uppercase hover:text-indigo-600 dark:hover:text-indigo-400 transition-colors"
                  >
                    {specials} {specials === 1 ? "special" : "specials"}
                  </button>
                )}
              </div>
            </div>
          </div>

          <div className="mt-2.5 flex gap-2">
            <button
              onClick={action.onClick}
              disabled={!action.onClick}
              className="flex-1 flex items-center justify-center gap-2 bg-zinc-900 dark:bg-zinc-100 text-white dark:text-zinc-900 py-1.5 rounded-lg text-[11px] font-black shadow-sm transition-all enabled:active:scale-95 enabled:hover:bg-zinc-800 dark:enabled:hover:bg-white disabled:bg-zinc-200 dark:disabled:bg-zinc-800 disabled:text-zinc-400 dark:disabled:text-zinc-500 disabled:cursor-not-allowed"
            >
              <action.Icon size={12} />
              {action.label}
            </button>
            {!show.isArchived && (
              <button
                onClick={onWatchLater}
                className={cn(
                  "px-2.5 rounded-lg transition-all active:scale-95",
                  show.status === "want-to-watch"
                    ? "bg-indigo-600 text-white"
                    : "bg-zinc-100 dark:bg-zinc-700 text-zinc-500 dark:text-zinc-300 hover:bg-zinc-200 dark:hover:bg-zinc-600",
                )}
                title={show.status === "want-to-watch" ? "Start Watching" : "Watch Later"}
                aria-label={show.status === "want-to-watch" ? "Start Watching" : "Watch Later"}
              >
                <Bookmark size={14} />
              </button>
            )}
          </div>
        </div>
      </motion.div>
    );
  },
);

export default WatchNowShowCard;
