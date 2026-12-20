/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import type { TmdbSearchSuggestion } from "../lib/types";
import { cn } from "../lib/utils";
import { MediaTypeBadge } from "./MediaType";
import { PosterImage } from "./PosterImage";

// A TMDB search result in Add Title, Add Recommendation and Find on TMDB.
// With `taken`, why it can't be picked (the profile has it), it is dimmed
// and says so.
export default function TmdbSuggestionRow({
  suggestion,
  taken,
  small = false,
  onPick,
}: {
  key?: React.Key;
  suggestion: TmdbSearchSuggestion;
  taken?: string | null;
  small?: boolean;
  onPick: () => void;
}) {
  return (
    <button
      type="button"
      aria-disabled={!!taken}
      onClick={() => {
        if (!taken) onPick();
      }}
      className={cn(
        "w-full flex items-center gap-3 p-3 transition-colors text-left group border-b border-zinc-50 dark:border-zinc-700 last:border-0",
        taken
          ? "opacity-60 cursor-default bg-zinc-50/50 dark:bg-zinc-800/50"
          : "hover:bg-zinc-50 dark:hover:bg-zinc-700/50 cursor-pointer",
      )}
    >
      <div
        className={cn(
          "bg-zinc-100 dark:bg-zinc-700 rounded overflow-hidden flex-shrink-0",
          small ? "w-8 h-12" : "w-10 h-14",
        )}
      >
        <PosterImage url={suggestion.posterUrl} className="w-full h-full object-cover" />
      </div>
      <div className="flex-1 min-w-0">
        <p
          className={cn(
            "font-bold text-zinc-900 dark:text-zinc-100 transition-colors truncate text-sm",
            !taken && "group-hover:text-indigo-600",
          )}
        >
          {suggestion.title}
        </p>
        <div className="flex items-center gap-2">
          <MediaTypeBadge mediaType={suggestion.mediaType} />
          {suggestion.year && (
            <p className="text-[10px] text-zinc-500 font-medium">{suggestion.year}</p>
          )}
          {taken && (
            <span className="text-[9px] font-black uppercase tracking-wider px-1.5 py-0.5 rounded-sm bg-indigo-100 text-indigo-700 dark:bg-indigo-900/30 dark:text-indigo-300">
              {taken}
            </span>
          )}
        </div>
      </div>
    </button>
  );
}
