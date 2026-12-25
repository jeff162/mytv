/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Find on TMDB: gives a title entered by hand the TMDB title it is
// (titleMatch.ts).
// - The search opens on the title as it was typed and lists only titles of
//   its type. The type is the user's own choice, so a film is no match for a
//   show.
// - A title the profile already has is listed but can't be picked, so a copy
//   the user can see is theirs to sort out. One added elsewhere meanwhile is
//   combined by the server (server/services/titleCopies.ts).
// - A picked result is shown with what it changes before it is saved, and the
//   save can be undone.

import React, { useEffect, useMemo, useState } from "react";
import { ArrowLeft, Check, Loader2, X } from "lucide-react";
import { api, ServerUnreachableError } from "../lib/api";
import { useLibrary } from "../lib/LibraryContext";
import { useRecs } from "../lib/RecsContext";
import { useToast } from "../lib/ToastContext";
import { suggestServices } from "../lib/sourceGraph";
import { isSameTmdbTitle, type MediaType } from "../lib/titleIdentity";
import { isPositionListed, matchedShowUpdate } from "../lib/titleMatch";
import type { Recommendation, SearchResult, Show, TmdbSearchSuggestion } from "../lib/types";
import {
  getLastWatchedEpisodeString,
  getNextEpisodeString,
  getRecommendationDetails,
  getTrackedStatus,
  parseTmdbData,
} from "../lib/utils";
import { trackedLabel } from "./AddShowModal";
import Dialog from "./Dialog";
import { MediaTypeBadge } from "./MediaType";
import NeedsServer from "./NeedsServer";
import { PosterImage } from "./PosterImage";
import ServicePicker from "./ServicePicker";
import TmdbSuggestionRow from "./TmdbSuggestionRow";

function searchError(error: unknown): string | null {
  // NeedsServer takes over.
  if (error instanceof ServerUnreachableError) return null;
  return (error as { error?: unknown })?.error === "TMDB not configured" ||
    (error as Error)?.message === "TMDB not configured"
    ? "The MyTV server has no TMDB key, so it can't search."
    : "TMDB search failed. Try again.";
}

function FindOnTmdb({
  title,
  mediaType,
  takenLabel,
  onPicked,
  picked,
  onBack,
  onSave,
  onClose,
  children,
}: {
  title: string;
  mediaType: MediaType;
  // Why the profile can't take a result: it has the title already.
  takenLabel: (suggestion: TmdbSearchSuggestion) => string | null;
  picked: SearchResult | null;
  onPicked: (result: SearchResult) => void;
  onBack: () => void;
  onSave: () => Promise<void>;
  onClose: () => void;
  // What saving the picked result changes and keeps.
  children?: React.ReactNode;
}) {
  const [query, setQuery] = useState(title);
  const [results, setResults] = useState<TmdbSearchSuggestion[] | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);

  useEffect(() => {
    const text = query.trim();
    setResults(null);
    setError(null);
    if (!text) return;
    let replaced = false;
    const timer = setTimeout(
      async () => {
        try {
          const data = await api.searchSuggestions(text);
          if (!replaced) setResults(data.results.filter((s) => s.mediaType === mediaType));
        } catch (e) {
          if (!replaced) setError(searchError(e));
        }
      },
      text === title.trim() ? 0 : 400,
    );
    return () => {
      replaced = true;
      clearTimeout(timer);
    };
  }, [query, title, mediaType]);

  const pick = async (suggestion: TmdbSearchSuggestion) => {
    if (busy) return;
    setBusy(true);
    setError(null);
    try {
      onPicked(await api.getSearchResult(suggestion.mediaType, suggestion.tmdbId));
    } catch (e) {
      setError(searchError(e));
    } finally {
      setBusy(false);
    }
  };

  const save = async () => {
    if (busy) return;
    setBusy(true);
    try {
      await onSave();
    } finally {
      setBusy(false);
    }
  };

  const details = parseTmdbData(picked?.tmdbData);
  const year = getRecommendationDetails(details)?.year;

  return (
    <Dialog
      labelledBy="find-on-tmdb-title"
      bodyClassName="px-6 pb-6 space-y-4"
      header={
        <div className="px-6 pt-6 pb-4 flex justify-between items-center">
          <div className="min-w-0">
            <h2
              id="find-on-tmdb-title"
              className="text-xl font-bold text-zinc-900 dark:text-zinc-100 uppercase tracking-tight"
            >
              Find on TMDB
            </h2>
            <p className="text-xs text-zinc-500 font-bold mt-0.5 opacity-60 truncate">{title}</p>
          </div>
          <button
            type="button"
            onClick={onClose}
            aria-label="Close"
            className="p-2 text-zinc-400 hover:text-zinc-600 transition-colors"
          >
            <X size={24} />
          </button>
        </div>
      }
      footer={
        picked && (
          <div className="px-6 pb-6 pt-2 flex gap-3">
            <button
              type="button"
              onClick={onBack}
              disabled={busy}
              className="px-4 py-3 rounded-2xl text-sm font-bold flex items-center gap-1.5 bg-zinc-100 dark:bg-zinc-800 text-zinc-600 dark:text-zinc-300 disabled:opacity-50"
            >
              <ArrowLeft size={16} /> Back
            </button>
            <button
              type="button"
              onClick={() => void save()}
              disabled={busy}
              className="flex-1 bg-indigo-600 text-white py-3 rounded-2xl text-sm font-black hover:bg-indigo-700 transition-all disabled:opacity-50 flex items-center justify-center gap-2"
            >
              {busy ? <Loader2 size={18} className="animate-spin" /> : <Check size={18} />}
              Use This Title
            </button>
          </div>
        )
      }
    >
      {picked ? (
        <>
          <div className="flex gap-4">
            <div className="w-20 h-28 shrink-0 bg-zinc-100 dark:bg-zinc-800 rounded-xl overflow-hidden">
              <PosterImage url={picked.posterUrl} className="w-full h-full object-cover" />
            </div>
            <div className="min-w-0">
              <h3 className="font-bold text-zinc-900 dark:text-zinc-100 leading-tight">
                {picked.title}
              </h3>
              <div className="flex items-center gap-2 mt-1">
                <MediaTypeBadge mediaType={picked.mediaType} />
                {year && <span className="text-[10px] text-zinc-500 font-medium">{year}</span>}
              </div>
              {picked.description && (
                <p className="mt-2 text-xs text-zinc-500 dark:text-zinc-400 line-clamp-4">
                  {picked.description}
                </p>
              )}
            </div>
          </div>
          {children}
        </>
      ) : (
        <NeedsServer action="find it on TMDB">
          <input
            aria-label="Title to search"
            autoFocus
            placeholder="Title..."
            className="w-full bg-zinc-50 dark:bg-zinc-800 border-2 border-zinc-100 dark:border-zinc-700 rounded-2xl px-5 py-3 focus:border-indigo-500 outline-none text-base font-bold transition-all"
            value={query}
            onChange={(e) => setQuery(e.target.value)}
          />
          {error && <p className="mt-3 text-xs text-red-600 dark:text-red-400">{error}</p>}
          {results?.length === 0 && (
            <p className="mt-3 text-xs italic text-zinc-500 dark:text-zinc-400">
              No {mediaType === "movie" ? "movies" : "shows"} found. Try another spelling.
            </p>
          )}
          {!!results?.length && (
            <div
              className={`mt-3 rounded-2xl border border-zinc-100 dark:border-zinc-700 overflow-hidden ${busy ? "opacity-50" : ""}`}
            >
              {results.map((s) => (
                <TmdbSuggestionRow
                  key={s.tmdbId}
                  suggestion={s}
                  taken={takenLabel(s)}
                  onPick={() => void pick(s)}
                />
              ))}
            </div>
          )}
        </NeedsServer>
      )}
    </Dialog>
  );
}

const NOTE_CLASS = "text-xs text-zinc-600 dark:text-zinc-300 leading-relaxed";

export function FindShowOnTmdb({ show, onClose }: { show: Show; onClose: () => void }) {
  const { shows, sources, updateProgress, addSource } = useLibrary();
  const toast = useToast();
  const [picked, setPicked] = useState<SearchResult | null>(null);
  const [service, setService] = useState("");
  const isMovie = show.mediaType === "movie";
  const suggestions = useMemo(
    () => (picked && !isMovie ? suggestServices(parseTmdbData(picked.tmdbData), sources) : null),
    [picked, isMovie, sources],
  );
  // The show as saving would leave it.
  const matched = picked && { ...show, ...matchedShowUpdate(show, picked) };
  const upNext = matched && getNextEpisodeString(matched);

  const pick = (result: SearchResult) => {
    // As in Add Title, filled in only when one source carries the show.
    const { matches } = isMovie
      ? { matches: [] }
      : suggestServices(parseTmdbData(result.tmdbData), sources);
    setService(matches.length === 1 ? matches[0] : "");
    setPicked(result);
  };

  const save = async () => {
    if (!picked) return;
    const current = shows.find((s) => s.id === show.id) ?? show;
    const updates = matchedShowUpdate(current, picked);
    const chosen = service.trim();
    if (!isMovie && !current.service && chosen) {
      if (!sources.some((s) => s.name.toLowerCase() === chosen.toLowerCase())) {
        await addSource({ name: chosen, type: "streaming", isActive: 1 });
      }
      updates.service = chosen;
    }
    const { saved, undo } = updateProgress(show.id, updates);
    if (await saved) toast.undo(`Matched: ${picked.title}`, undo);
    else toast.error("Failed to save the match.");
    onClose();
  };

  return (
    <FindOnTmdb
      title={show.title}
      mediaType={show.mediaType}
      takenLabel={(s) => {
        const existing = shows.find((other) => isSameTmdbTitle(other, s));
        return existing ? trackedLabel(getTrackedStatus(existing)) : null;
      }}
      picked={picked}
      onPicked={pick}
      onBack={() => setPicked(null)}
      onSave={save}
      onClose={onClose}
    >
      {matched && isMovie && <p className={NOTE_CLASS}>Your rating and notes stay.</p>}
      {matched && !isMovie && (
        <>
          <p className={NOTE_CLASS}>
            Your progress ({getLastWatchedEpisodeString(matched)}), rating and notes stay.
            {isPositionListed(matched) && upNext && ` Up Next: ${upNext}.`}
          </p>
          {!isPositionListed(matched) && (
            <p className="text-xs font-medium text-amber-600 dark:text-amber-500">
              TMDB doesn't list the episode you're at. Set it in Update Progress afterwards.
            </p>
          )}
          {!show.service && (
            <ServicePicker
              value={service}
              onChange={setService}
              suggestions={suggestions ?? undefined}
            />
          )}
        </>
      )}
    </FindOnTmdb>
  );
}

export function FindRecommendationOnTmdb({
  rec,
  onClose,
}: {
  rec: Recommendation;
  onClose: () => void;
}) {
  const { recs, updateRecommendation } = useRecs();
  const toast = useToast();
  const [picked, setPicked] = useState<SearchResult | null>(null);

  const save = async () => {
    if (!picked) return;
    const saved = await updateRecommendation(rec.id, {
      tmdbId: picked.tmdbId ?? null,
      title: picked.title,
      posterUrl: picked.posterUrl || null,
      tmdbData: picked.tmdbData ?? null,
    });
    if (saved) {
      toast.undo(`Matched: ${picked.title}`, async () => {
        const undone = await updateRecommendation(rec.id, {
          tmdbId: null,
          title: rec.title,
          posterUrl: null,
          tmdbData: null,
        });
        if (!undone) toast.error("Failed to undo the match.");
      });
    } else {
      toast.error("Failed to save the match.");
    }
    onClose();
  };

  return (
    <FindOnTmdb
      title={rec.title}
      mediaType={rec.mediaType}
      takenLabel={(s) =>
        recs.some((other) => isSameTmdbTitle(other, s)) ? "Already Recommended" : null
      }
      picked={picked}
      onPicked={setPicked}
      onBack={() => setPicked(null)}
      onSave={save}
      onClose={onClose}
    >
      <p className={NOTE_CLASS}>Who recommended it and the notes stay.</p>
    </FindOnTmdb>
  );
}
