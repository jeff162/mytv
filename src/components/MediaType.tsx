/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import { cn } from "../lib/utils";
import type { MediaType } from "../lib/titleIdentity";

const LABELS: Record<MediaType, string> = { tv: "TV", movie: "Movie" };

// Tells a series from a film of the same name in search results. Flutter's
// `MediaTypeBadge` matches it.
export function MediaTypeBadge({ mediaType }: { mediaType: MediaType }) {
  return (
    <span
      className={cn(
        "text-[9px] font-black uppercase tracking-wider px-1.5 py-0.5 rounded-sm",
        mediaType === "movie"
          ? "bg-amber-100 text-amber-700 dark:bg-amber-900/30 dark:text-amber-300"
          : "bg-blue-100 text-blue-700 dark:bg-blue-900/30 dark:text-blue-300",
      )}
    >
      {LABELS[mediaType]}
    </span>
  );
}

// TV or Movie for a title typed in without a TMDB match, where nothing else
// says which it is. Picking a search result sets the type instead. Styled
// as the Sources form's Streaming / OTA switch; Flutter's `MediaTypeChoice`
// matches it.
export function MediaTypeChoice({
  value,
  onChange,
}: {
  value: MediaType;
  onChange: (value: MediaType) => void;
}) {
  return (
    <div
      role="group"
      aria-label="Type"
      className="flex gap-2 p-1 bg-zinc-100 dark:bg-zinc-800 rounded-xl"
    >
      {(["tv", "movie"] as const).map((type) => (
        <button
          key={type}
          type="button"
          aria-pressed={value === type}
          onClick={() => onChange(type)}
          className={cn(
            "flex-1 py-2 px-3 rounded-lg text-xs font-bold transition-all",
            value === type
              ? "bg-white dark:bg-zinc-700 shadow-sm text-indigo-600"
              : "text-zinc-500",
          )}
        >
          {LABELS[type]}
        </button>
      ))}
    </div>
  );
}
