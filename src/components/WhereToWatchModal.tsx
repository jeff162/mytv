/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Where a title can be watched, from the TMDB providers stored with it:
// every provider by kind, the profile's sources marked, and a service to
// watch on (not a store) offered as a new source. Opened from a movie's
// availability line on Watch Now or Library, and from a recommendation's card, which
// adds the title's details above (`about`) and its Accept and Delete
// buttons below (`actions`). Flutter's
// `showWhereToWatchDialog` matches it.

import { useState, type ReactNode } from "react";
import { ExternalLink, X } from "lucide-react";
import { motion } from "motion/react";
import { useLibrary } from "../lib/LibraryContext";
import { movieProviders, type MovieProviderKind } from "../lib/movieAvailability";
import type { Show, Source, TmdbShowData } from "../lib/types";
import { cn, parseTmdbData } from "../lib/utils";
import JustWatchCredit from "./JustWatchCredit";

const WATCH_ON_KINDS = new Set<MovieProviderKind>(["flatrate", "free", "ads"]);

const PROVIDER_KIND_LABELS: Record<MovieProviderKind, string> = {
  flatrate: "Subscription required",
  free: "Free",
  ads: "Free with ads",
  rent: "Rent",
  buy: "Buy",
};

export default function WhereToWatchModal({
  heading,
  subheading,
  tmdbData,
  sources,
  about,
  actions,
  onClose,
}: {
  heading: string;
  subheading?: string | null;
  tmdbData: Show["tmdbData"] | TmdbShowData | string | null | undefined;
  sources: Source[];
  // Shown above the providers, which then get a "Where to watch" heading.
  about?: ReactNode;
  // Buttons shown under the providers, above the credits.
  actions?: ReactNode;
  onClose: () => void;
}) {
  const { addSource } = useLibrary();
  const [adding, setAdding] = useState<string | null>(null);
  const groups = movieProviders(parseTmdbData(tmdbData), sources);
  // Adding a service moves a movie to Available, or a show's card to "On
  // …", when the source is on.
  const addAsSource = async (name: string) => {
    setAdding(name);
    try {
      await addSource({ name, type: "streaming", isActive: 1 });
    } finally {
      setAdding(null);
    }
  };
  // TMDB data is written by whichever client stored the row, so only a web address is linked.
  const providersLink = parseTmdbData(tmdbData)?.watch_providers?.link;
  const tmdbLink =
    typeof providersLink === "string" && /^https:\/\//i.test(providersLink) ? providersLink : null;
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
        aria-label={subheading ? `${heading}: ${subheading}` : heading}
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
          {heading}
        </h2>
        {subheading ? (
          <p className="text-xs text-zinc-500 mb-4 truncate pr-10">{subheading}</p>
        ) : (
          <div className="mb-4" />
        )}
        <div className="flex-1 overflow-y-auto min-h-0 space-y-4">
          {about}
          {about && (
            <h3 className="text-sm font-bold text-zinc-900 dark:text-zinc-100 pt-1">
              Where to watch
            </h3>
          )}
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
        {actions && <div className="mt-4 flex gap-2">{actions}</div>}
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
