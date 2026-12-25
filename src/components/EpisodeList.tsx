/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import { useEffect, useRef, useState } from "react";
import { Check, Circle, Loader2, Minus, MoreHorizontal } from "lucide-react";
import { shownEpisodeState, type EpisodeChoice, type ProgressState } from "../lib/episodeMarks";
import type { TmdbSeasonDetails } from "../lib/types";
import { cn, hasAiredByDate } from "../lib/utils";

// A season's episodes in Update Progress, each with its state. A row says
// watched up to here, and its other choices are behind the dots. A special
// cannot hold the position, so a tap on its row moves it to the next state
// instead, unwatched to watched to skipped and back (`NEXT_STATE`).

const STATES = {
  watched: { label: "Watched", Icon: Check, className: "text-green-600 dark:text-green-400" },
  skipped: { label: "Skipped", Icon: Minus, className: "text-amber-600 dark:text-amber-400" },
  unwatched: { label: "Not watched", Icon: Circle, className: "text-zinc-300 dark:text-zinc-600" },
};

// What a tap on a special's row chooses.
const NEXT_STATE = {
  unwatched: "watched",
  watched: "skip",
  skipped: "not-watched",
} as const;

interface EpisodeListProps {
  season: number;
  episodes: TmdbSeasonDetails["episodes"];
  loading: boolean;
  progress: ProgressState;
  // Up Next, when it is in this season.
  upNext?: number | null;
  onChoose: (choice: EpisodeChoice) => void;
}

export default function EpisodeList({
  season,
  episodes,
  loading,
  progress,
  upNext = null,
  onChoose,
}: EpisodeListProps) {
  const [open, setOpen] = useState<number | null>(null);
  const listRef = useRef<HTMLDivElement>(null);
  const isSpecials = season === 0;
  const last = progress.currentSeason === season ? progress.currentEpisode : null;

  // Starts with the last episode in view, and stays put from then on. Starts
  // at Up Next instead where the position is not in this season (the
  // specials, a newly aired season), or is past it: an episode set back to
  // Not watched, unless a choice made since has watched or skipped it.
  const placed = useRef(false);
  const upNextIsEarlier =
    last !== null &&
    upNext !== null &&
    upNext < last &&
    shownEpisodeState(progress, season, upNext) === "unwatched";
  const start = upNextIsEarlier ? upNext : (last ?? upNext);
  useEffect(() => {
    const list = listRef.current;
    if (placed.current || !list || episodes.length === 0) return;
    placed.current = true;
    const row = list.querySelector<HTMLElement>(`[data-episode="${start}"]`);
    if (row) list.scrollTop = row.offsetTop - list.clientHeight / 3;
  }, [episodes, start]);

  return (
    <div
      ref={listRef}
      className="relative max-h-[34vh] overflow-y-auto rounded-xl border-2 border-zinc-100 dark:border-zinc-700 divide-y divide-zinc-100 dark:divide-zinc-800 text-sm text-zinc-900 dark:text-zinc-100"
    >
      {!isSpecials && (
        <button
          onClick={() => onChoose({ kind: "up-to", season, episode: 0 })}
          data-episode={0}
          aria-pressed={last === 0}
          className={cn(
            "w-full px-3 py-2 pl-10 text-left font-bold text-zinc-500 dark:text-zinc-400",
            last === 0 && "bg-indigo-50 dark:bg-indigo-900/30",
          )}
        >
          None of this season
        </button>
      )}
      {loading && (
        <div className="flex justify-center p-3">
          <Loader2 size={16} className="animate-spin text-indigo-500" />
        </div>
      )}
      {episodes.map(({ id, episodeNumber, name, airDate }) => {
        const state = shownEpisodeState(progress, season, episodeNumber);
        const { label, Icon, className } = STATES[state];
        const future = !!airDate && !hasAiredByDate(airDate);
        const unnamed = !name || /^Episode \d+$/i.test(name.trim());
        const title = future ? airDate : unnamed ? `Episode ${episodeNumber}` : name;
        const isOpen = open === episodeNumber;
        const toggle = () => setOpen(isOpen ? null : episodeNumber);
        const choices: Array<[EpisodeChoice["kind"], string]> = [];
        if (state !== "watched")
          choices.push(["watched", isSpecials ? "Watched" : "Just this one"]);
        if (state !== "skipped") choices.push(["skip", "Skip"]);
        if (state !== "unwatched") choices.push(["not-watched", "Not watched"]);
        const choose = (kind: EpisodeChoice["kind"]) => {
          onChoose({ kind, season, episode: episodeNumber, tmdbEpisodeId: id });
          setOpen(null);
        };
        return (
          <div
            key={episodeNumber}
            data-episode={episodeNumber}
            className={cn(last === episodeNumber && "bg-indigo-50 dark:bg-indigo-900/30")}
          >
            <div className="flex items-center">
              <button
                onClick={() => choose(isSpecials ? NEXT_STATE[state] : "up-to")}
                title={isSpecials ? undefined : "Watched up to here"}
                className="flex-1 min-w-0 flex items-center gap-2 py-2 pl-3 text-left"
              >
                <Icon size={16} className={cn("flex-shrink-0", className)} aria-label={label} />
                <span className="w-6 flex-shrink-0 text-right font-bold text-zinc-400">
                  {episodeNumber}
                </span>
                <span
                  className={cn(
                    "flex-1 min-w-0 truncate font-bold",
                    (state === "skipped" || future) && "text-zinc-400 dark:text-zinc-500",
                  )}
                >
                  {title}
                </span>
                {(state === "skipped" || last === episodeNumber) && (
                  <span className="flex-shrink-0 text-[10px] uppercase font-bold text-zinc-400">
                    {state === "skipped" ? "Skipped" : "Last episode"}
                  </span>
                )}
              </button>
              <button
                onClick={toggle}
                aria-expanded={isOpen}
                aria-label={`More for episode ${episodeNumber}`}
                className="flex-shrink-0 px-3 py-2 text-zinc-400 hover:text-indigo-500 transition-colors"
              >
                <MoreHorizontal size={16} />
              </button>
            </div>
            {isOpen && (
              <div className="flex flex-wrap gap-2 px-3 pb-2 pl-10">
                {choices.map(([kind, text]) => (
                  <button
                    key={kind}
                    onClick={() => choose(kind)}
                    className="px-3 py-1.5 rounded-lg text-xs font-bold bg-zinc-100 dark:bg-zinc-800 text-zinc-600 dark:text-zinc-300 hover:bg-zinc-200 dark:hover:bg-zinc-700 transition-colors"
                  >
                    {text}
                  </button>
                ))}
              </div>
            )}
          </div>
        );
      })}
    </div>
  );
}
