/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// --- Watch Now: Movies ---
// The movies not yet watched, in three sections (movieAvailability.ts
// decides which and in what order): Available, Elsewhere and Coming. A card
// follows the show card's layout (ui-patterns.md → Show card actions): the
// availability line takes the progress line's place and lists every
// provider, the pencil opens the Notes dialog (where a movie's Delete is),
// and Watched opens the archive dialog, which moves the movie to the
// Library archive. Flutter's `MovieWatchList` matches it.

import { useMemo, useState, type ReactNode } from "react";
import { CheckCircle2, Edit3, ExternalLink, X } from "lucide-react";
import { AnimatePresence, motion } from "motion/react";
import { useLibrary, type AnnotatedShow } from "../lib/LibraryContext";
import {
  isNewlyAvailable,
  movieProviders,
  watchNowMovieSections,
  type MovieAvailabilityLine,
  type MovieListing,
  type MovieProviderKind,
} from "../lib/movieAvailability";
import type { Source } from "../lib/types";
import { cn, formatDate, parseTmdbData, todayCalendarDate } from "../lib/utils";
import ArchiveModal from "./ArchiveModal";
import Portal from "./Portal";
import JustWatchCredit from "./JustWatchCredit";

const WATCH_ON_KINDS = new Set<MovieProviderKind>(["flatrate", "free", "ads"]);

const PROVIDER_KIND_LABELS: Record<MovieProviderKind, string> = {
  flatrate: "Subscription required",
  free: "Free",
  ads: "Free with ads",
  rent: "Rent",
  buy: "Buy",
};

// Flutter's `movieAvailabilityText` writes the same.
export function movieAvailabilityText(line: MovieAvailabilityLine, today: string): string {
  switch (line.kind) {
    case "on":
      return `On ${line.name}`;
    case "paused":
      return `On ${line.name} · paused`;
    case "free":
      return `Free on ${line.name}`;
    case "streaming":
      return `Streaming on ${line.name}`;
    case "rent":
      return `Rent on ${line.name}`;
    case "buy":
      return `Buy on ${line.name}`;
    case "notStreaming":
      return "Not streaming";
    case "coming":
      if (!line.date) return "Release date not announced";
      if (line.dateKind === "digital") return `Digital release ${formatDate(line.date)}`;
      return line.date > today
        ? `In theaters ${formatDate(line.date)}`
        : `In theaters since ${formatDate(line.date)}`;
  }
}

function movieDetailsLine(show: AnnotatedShow): string | null {
  const data = parseTmdbData(show.tmdbData);
  const year = data?.release_date?.slice(0, 4);
  const runtime = data?.runtime;
  const parts = [
    year && /^\d{4}$/.test(year) ? year : null,
    runtime && runtime > 0 ? `${Math.floor(runtime / 60)}h ${runtime % 60}m` : null,
  ].filter(Boolean);
  return parts.length > 0 ? parts.join(" · ") : null;
}

function MovieProvidersModal({
  show,
  sources,
  onClose,
}: {
  show: AnnotatedShow;
  sources: Source[];
  onClose: () => void;
}) {
  const { addSource } = useLibrary();
  const [adding, setAdding] = useState<string | null>(null);
  const groups = movieProviders(show.tmdbData, sources);
  // A service to watch on (not a store to rent or buy from) can be made a
  // source from here, which moves the movie to Available when it is on.
  const addAsSource = async (name: string) => {
    setAdding(name);
    try {
      await addSource({ name, type: "streaming", isActive: 1 });
    } finally {
      setAdding(null);
    }
  };
  const tmdbLink = parseTmdbData(show.tmdbData)?.watch_providers?.link;
  return (
    <motion.div
      initial={{ opacity: 0 }}
      animate={{ opacity: 1 }}
      exit={{ opacity: 0 }}
      onClick={onClose}
      className="fixed inset-0 z-[70] flex items-end sm:items-center justify-center p-4 pb-24 sm:pb-4 bg-zinc-900/40 backdrop-blur-sm"
    >
      <motion.div
        initial={{ y: "100%", opacity: 0 }}
        animate={{ y: 0, opacity: 1 }}
        exit={{ y: "100%", opacity: 0 }}
        onClick={(e) => e.stopPropagation()}
        role="dialog"
        aria-label={`Where to watch ${show.title}`}
        className="bg-white dark:bg-zinc-900 w-full max-w-sm rounded-3xl p-6 shadow-2xl relative max-h-[85vh] flex flex-col overflow-hidden"
      >
        <button
          onClick={onClose}
          aria-label="Close"
          className="absolute top-4 right-4 p-2 text-zinc-400 hover:text-zinc-900 dark:hover:text-zinc-100 transition-colors"
        >
          <X size={20} />
        </button>
        <h2 className="text-lg font-bold text-zinc-900 dark:text-zinc-100 italic tracking-tight pr-10">
          Where to watch
        </h2>
        <p className="text-xs text-zinc-500 mb-4 truncate pr-10">{show.title}</p>
        <div className="flex-1 overflow-y-auto min-h-0 space-y-4">
          {groups.length === 0 ? (
            <p className="text-sm text-zinc-400 italic">
              No streaming, rental or purchase options in your region yet.
            </p>
          ) : (
            groups.map((group) => (
              <section key={group.kind}>
                <h3 className="text-[10px] font-black uppercase tracking-widest text-zinc-400 mb-1.5">
                  {PROVIDER_KIND_LABELS[group.kind]}
                </h3>
                <ul className="space-y-1">
                  {group.providers.map((provider) => (
                    <li
                      key={provider.name}
                      className="flex items-center justify-between gap-2 text-sm text-zinc-800 dark:text-zinc-200"
                    >
                      <span className="truncate">{provider.name}</span>
                      {!provider.source && WATCH_ON_KINDS.has(group.kind) && (
                        <button
                          type="button"
                          onClick={() => addAsSource(provider.name)}
                          disabled={adding !== null}
                          className="text-[10px] font-bold text-indigo-600 dark:text-indigo-400 hover:bg-indigo-50 dark:hover:bg-indigo-900/30 px-1.5 py-0.5 rounded shrink-0 disabled:opacity-50"
                        >
                          {adding === provider.name ? "Adding…" : "Add as source"}
                        </button>
                      )}
                      {provider.source && (
                        <span
                          className={cn(
                            "text-[8px] font-black uppercase tracking-wider px-1.5 py-0.5 rounded shrink-0",
                            provider.source.active
                              ? "bg-green-100 text-green-700 dark:bg-green-900/30 dark:text-green-400"
                              : "bg-amber-50 text-amber-600 dark:bg-amber-500/10 dark:text-amber-500",
                          )}
                        >
                          {provider.source.active ? "Your source" : "Paused"}
                        </span>
                      )}
                    </li>
                  ))}
                </ul>
              </section>
            ))
          )}
        </div>
        <div className="mt-4 pt-3 border-t border-zinc-100 dark:border-zinc-800 flex items-center justify-between gap-3">
          <JustWatchCredit />
          {tmdbLink && (
            <a
              href={tmdbLink}
              target="_blank"
              rel="noreferrer"
              className="text-[10px] font-bold text-indigo-600 dark:text-indigo-400 flex items-center gap-1 shrink-0"
            >
              Details on TMDB <ExternalLink size={10} />
            </a>
          )}
        </div>
      </motion.div>
    </motion.div>
  );
}

function MovieCard({
  listing,
  today,
  onOpenProviders,
  onOpenNotes,
  onWatched,
}: {
  listing: MovieListing<AnnotatedShow>;
  today: string;
  onOpenProviders: () => void;
  onOpenNotes: () => void;
  onWatched: () => void;
}) {
  const { movie: show, availability } = listing;
  const isNew = availability.section === "available" && isNewlyAvailable(show, Date.now());
  const details = movieDetailsLine(show);
  return (
    <motion.div
      layout
      initial={{ opacity: 0, y: 20 }}
      animate={{ opacity: 1, y: 0 }}
      exit={{ opacity: 0, scale: 0.95 }}
      className="bg-white dark:bg-zinc-800 rounded-2xl p-3 shadow-sm border border-zinc-100 dark:border-zinc-700 flex gap-4 overflow-hidden"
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
          {details && (
            <div className="text-[9px] font-bold uppercase tracking-tight text-zinc-400 mb-1">
              {details}
            </div>
          )}
          <div className="flex items-center gap-2 min-w-0 mb-0.5">
            <h3 className="font-bold text-zinc-900 dark:text-zinc-100 leading-tight truncate text-[15px]">
              {show.title}
            </h3>
            <button
              onClick={onOpenNotes}
              className="p-1 text-zinc-300 hover:text-indigo-500 transition-colors"
              title="Notes"
              aria-label="Notes"
            >
              <Edit3 size={12} />
            </button>
          </div>
          <button
            onClick={onOpenProviders}
            className="-mx-1 px-1 rounded text-left text-xs text-indigo-600 dark:text-indigo-400 font-black hover:bg-indigo-50 dark:hover:bg-indigo-900/30 transition-colors"
            title="Where to watch"
          >
            {movieAvailabilityText(availability.line, today)}
          </button>
        </div>

        <button
          onClick={onWatched}
          className="mt-2.5 flex items-center justify-center gap-2 bg-zinc-900 dark:bg-zinc-100 text-white dark:text-zinc-900 py-1.5 rounded-lg text-[11px] font-black shadow-sm transition-all active:scale-95 hover:bg-zinc-800 dark:hover:bg-white"
        >
          <CheckCircle2 size={12} />
          Watched
        </button>
      </div>
    </motion.div>
  );
}

const SECTIONS = [
  { key: "available", title: "Available", empty: "Nothing on your sources yet." },
  { key: "elsewhere", title: "Elsewhere", empty: null },
  { key: "coming", title: "Coming", empty: null },
] as const;

export default function MovieWatchList({
  movies,
  sources,
  emptyState,
}: {
  // The profile's titles after the page filter; anything not a movie is
  // left out.
  movies: AnnotatedShow[];
  sources: Source[];
  // Shown in place of the sections when no movie is listed.
  emptyState: ReactNode;
}) {
  const [providersFor, setProvidersFor] = useState<AnnotatedShow | null>(null);
  const [dialog, setDialog] = useState<{ show: AnnotatedShow; mode: "archive" | "review" } | null>(
    null,
  );
  const today = todayCalendarDate();
  const sections = useMemo(
    () => watchNowMovieSections(movies, sources, today),
    [movies, sources, today],
  );
  const total = sections.available.length + sections.elsewhere.length + sections.coming.length;

  return (
    <>
      {total === 0
        ? emptyState
        : SECTIONS.map(({ key, title, empty }) => {
            const listings = sections[key];
            if (listings.length === 0 && !empty) return null;
            return (
              <section key={key} className="mb-10">
                <div className="sticky top-0 -mx-4 px-4 py-3 bg-zinc-50/90 dark:bg-zinc-950/90 backdrop-blur-md z-20 mb-4 border-b border-zinc-100/50 dark:border-zinc-900/50 flex items-center justify-between">
                  <h2 className="text-xs uppercase tracking-[0.2em] text-zinc-400 font-black">
                    {title}
                  </h2>
                  {listings.length > 0 && (
                    <span className="text-[10px] text-zinc-400 font-bold">{listings.length}</span>
                  )}
                </div>
                <div className="grid gap-4 px-1">
                  <AnimatePresence mode="popLayout">
                    {listings.length > 0 ? (
                      listings.map((listing) => (
                        <MovieCard
                          key={listing.movie.id}
                          listing={listing}
                          today={today}
                          onOpenProviders={() => setProvidersFor(listing.movie)}
                          onOpenNotes={() => setDialog({ show: listing.movie, mode: "review" })}
                          onWatched={() => setDialog({ show: listing.movie, mode: "archive" })}
                        />
                      ))
                    ) : (
                      <p key="empty" className="text-sm text-zinc-400 italic text-center py-4">
                        {empty}
                      </p>
                    )}
                  </AnimatePresence>
                </div>
              </section>
            );
          })}

      {total > 0 && <JustWatchCredit className="text-center -mt-6 mb-4" />}

      <AnimatePresence>
        {providersFor && (
          <Portal>
            <MovieProvidersModal
              show={providersFor}
              sources={sources}
              onClose={() => setProvidersFor(null)}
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
    </>
  );
}
