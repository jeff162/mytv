/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Shared library state: the active profile's shows and sources.
//
// Every page that shows the library (WatchNow, ShowList, RecList,
// AddShowModal, ShareModal, ...) reads it through `useLibrary()` rather
// than fetching its own copy, so a change made on one page shows on the
// others, and `isSuspended` is worked out in one place. Mutators update
// the shared copy first and refetch only on failure, so a `markWatched`
// that succeeds costs no round trip.
//
// When the offline queue finishes replaying, `api.processSyncQueue()`
// fires `offline-sync-complete` and App.tsx passes it on as
// `mytv-force-refresh-data`. The contexts that hold server data, this one
// and RecsContext, refetch on it to show what the server made of the
// replayed changes; pages leave the event to them.

import React, {
  createContext,
  useContext,
  useEffect,
  useState,
  useCallback,
  useMemo,
  useRef,
} from "react";
import { useToast } from "./ToastContext";
import { useAuth } from "./AuthContext";
import { api, saveOfflineCopy } from "./api";
import { getWatchedChoice, getWatchedProgressUpdate, getWatchedRecord } from "./utils";
import {
  applyChoices,
  changedMarks,
  datedMarks,
  restoredMarks,
  withMarks,
  type EpisodeMarkLike,
} from "./episodeMarks";
import { getEffectiveActive } from "./sourceGraph";
import { sourceEdit, STALE_SOURCE_VERSION } from "./sourceVersions";
import { annotateShows, type AnnotatedShow } from "./libraryGroups";
import { createLocalEntityId } from "./offlineQueue";
import { putBack, putBackRow } from "./listRollback";
import type { Show, ShowInput, ShowUpdate, Source, SourceInput, SourceUpdate } from "./types";

export type { AnnotatedShow };

interface LibraryContextType {
  shows: AnnotatedShow[];
  sources: Source[];
  loading: boolean;
  error: Error | null;

  // Manual refetch from the server. Rarely needed — the context
  // listens for `mytv-force-refresh-data` already.
  refetch: () => Promise<void>;
  // Has the server fetch every title from TMDB again, except those it
  // has just fetched, then refetches. Used by Settings' Refresh.
  refresh: () => Promise<void>;
  // The same for the titles that are out of date, which the server judges
  // (server/services/titleRefresh.ts). Usually there are none.
  refreshIfDue: () => Promise<void>;

  // --- Show mutators ---
  // `send` creates the show on the server, POST /api/shows unless another
  // request makes it, such as accepting a recommendation. It is given the
  // show with its id, and resolves to the server's answer.
  addShow: (
    input: ShowInput,
    send?: (show: ShowInput & { id: string }) => Promise<unknown>,
  ) => Promise<Show | null>;
  // Resolves false if the change was not saved (and was rolled back).
  // `marks` are episodes whose mark changes with it.
  updateShow: (id: string, updates: ShowUpdate, marks?: EpisodeMarkLike[]) => Promise<boolean>;
  // updateShow with its undo, for a change of what has been watched.
  updateProgress: (
    id: string,
    updates: ShowUpdate,
    marks?: EpisodeMarkLike[],
  ) => { saved: Promise<boolean>; undo: () => void };
  // Resolves false if the delete was not saved (and the show is back).
  deleteShow: (id: string) => Promise<boolean>;
  // Bumps episode/season; rolls into the next aired season when
  // the current one is exhausted, and marks the show watching. Returns
  // this click's undo; the save itself continues in the background.
  markWatched: (show: AnnotatedShow) => () => void;
  // Un-archive: clears `isArchived` and sets status to 'want-to-watch',
  // because unarchiving shows interest and not a decision to start.
  restore: (show: AnnotatedShow) => Promise<void>;
  // Records the latest aired episode as acknowledged so the show
  // stops surfacing as a "New Release" until something newer airs.
  dismissNotification: (show: AnnotatedShow, season: number, episode: number) => Promise<void>;

  // --- Source mutators ---
  addSource: (input: SourceInput) => Promise<Source | null>;
  // [seen] is the source as its user saw it when making the change, whose
  // versions say which edits of it the change was made from.
  updateSource: (seen: Source, changes: SourceUpdate) => Promise<void>;
  deleteSource: (id: string) => Promise<void>;
}

const LibraryContext = createContext<LibraryContextType | undefined>(undefined);

export function LibraryProvider({ children }: { children: React.ReactNode }) {
  const { activeProfile } = useAuth();
  const toast = useToast();
  const [rawShows, setRawShowsState] = useState<Show[]>([]);
  // Show mutators read the latest shows from this ref, not from the
  // render they were created in. A second Watched click that lands
  // before React re-renders must build on the first click's optimistic
  // change; reading the rendered copy repeats the first click instead,
  // with the same position and base progress version.
  const rawShowsRef = useRef<Show[]>([]);
  const setRawShows = useCallback((next: Show[] | ((prev: Show[]) => Show[])) => {
    rawShowsRef.current = typeof next === "function" ? next(rawShowsRef.current) : next;
    setRawShowsState(rawShowsRef.current);
  }, []);
  // For a change made on this page (an edit, add or delete, or undoing one):
  // also saved as the offline copy of the list, so a reload while offline
  // still shows it. Loads from the server use setRawShows, since the request
  // saves its own answer.
  const changeShows = useCallback(
    (next: Show[] | ((prev: Show[]) => Show[])) => {
      setRawShows(next);
      saveOfflineCopy("/api/shows", rawShowsRef.current);
    },
    [setRawShows],
  );
  // Show saves go out one at a time so the server sees them in click
  // order; otherwise a later click could arrive first and make the
  // earlier one look stale.
  const showSaves = useRef<Promise<void>>(Promise.resolve());
  const [sources, setSourcesState] = useState<Source[]>([]);
  // The latest list, for a change applied when the server answers.
  const sourcesRef = useRef<Source[]>([]);
  const setSources = useCallback((next: Source[] | ((prev: Source[]) => Source[])) => {
    sourcesRef.current = typeof next === "function" ? next(sourcesRef.current) : next;
    setSourcesState(sourcesRef.current);
  }, []);
  // The profile the lists were last loaded for: null for no profile,
  // undefined before the first load. Loading is worked out from it rather
  // than set by the effect below, because the render with a new profile
  // comes before that effect, and would otherwise say the previous
  // profile's lists are loaded.
  const [loadedFor, setLoadedFor] = useState<string | null>();
  const loading = loadedFor !== (activeProfile?.id ?? null);
  const [error, setError] = useState<Error | null>(null);

  // Annotated view derived from raw state — auto-recomputes when
  // either shows or sources change, so toggling a source's
  // `isActive` instantly re-derives `isSuspended` for every show.
  const shows = useMemo(() => annotateShows(rawShows, sources), [rawShows, sources]);

  const refetch = useCallback(async () => {
    if (!activeProfile) {
      setRawShows([]);
      setSources([]);
      setLoadedFor(null);
      return;
    }
    try {
      setError(null);
      const [showsData, sourcesData] = await Promise.all([api.getShows(), api.getSources()]);
      setRawShows(Array.isArray(showsData) ? showsData : []);
      setSources(Array.isArray(sourcesData) ? sourcesData : []);
    } catch (e) {
      console.error("Library fetch failed", e);
      setError(e instanceof Error ? e : new Error(String(e)));
    } finally {
      setLoadedFor(activeProfile.id);
    }
  }, [activeProfile]);

  // Refetch when the active profile changes.
  useEffect(() => {
    refetch();
  }, [refetch]);

  // Refetch after the offline queue replays (see the top of the file).
  useEffect(() => {
    const handler = () => {
      refetch();
    };
    window.addEventListener("mytv-force-refresh-data", handler);
    return () => window.removeEventListener("mytv-force-refresh-data", handler);
  }, [refetch]);

  // --- Show mutators (optimistic) ---

  const updateShow = useCallback(
    async (
      id: string,
      updates: ShowUpdate,
      changedEpisodes: EpisodeMarkLike[] = [],
    ): Promise<boolean> => {
      const current = rawShowsRef.current.find((s) => s.id === id);
      // Mirror the server's PATCH rule (server/routes/shows.ts): when
      // `currentEpisode` / `currentSeason` / `isArchived=1` changes,
      // `lastWatchedAt` is bumped to now. We replicate that here so the
      // optimistic local state matches what the server will eventually
      // return. Without this, the WatchNow "Available" sort uses a
      // stale `lastWatchedAt` until the next refetch, and the order
      // visibly shifts when the next refresh / queue flush reconciles
      // the real timestamp. An explicit `lastWatchedAt` in `updates`
      // (e.g., the undo snapshot, or `startWatchingNewRelease`) wins.
      const enriched: ShowUpdate = { ...updates };
      if (
        enriched.lastWatchedAt === undefined &&
        (enriched.currentEpisode !== undefined ||
          enriched.currentSeason !== undefined ||
          enriched.isArchived === 1 ||
          changedEpisodes.some((mark) => mark.state === "watched"))
      ) {
        enriched.lastWatchedAt = Date.now();
      }
      const changesProgress =
        enriched.currentEpisode !== undefined || enriched.currentSeason !== undefined;
      // Watch Later is judged against the progress too (server/showProgress.ts),
      // but does not change it.
      const watchLater = !changesProgress && enriched.status === "want-to-watch";
      const baseProgressVersion =
        changesProgress || watchLater ? current?.progressVersion : undefined;
      // The server bumps progressVersion by one on a progress change, so
      // the next click's base matches what the server will hold.
      const optimistic =
        baseProgressVersion == null || watchLater
          ? enriched
          : { ...enriched, progressVersion: baseProgressVersion + 1 };
      const marks = datedMarks(current?.marks, changedEpisodes);
      const withChange = (s: Show): Show => ({
        ...s,
        ...optimistic,
        ...(marks.length > 0 ? { marks: withMarks(s.marks, marks) } : {}),
      });
      // A failed save puts back only the fields and marks it changed, so a
      // later click on the same show, already shown, is not wound back.
      const withoutChange = (s: Show): Show => {
        if (!current) return s;
        const touched = (m: EpisodeMarkLike) =>
          marks.some(
            (e) => e.seasonNumber === m.seasonNumber && e.episodeNumber === m.episodeNumber,
          );
        return {
          ...s,
          ...Object.fromEntries(
            Object.keys(optimistic).map((key) => [key, current[key as keyof Show]]),
          ),
          ...(marks.length > 0
            ? {
                marks: [
                  ...(s.marks ?? []).filter((m) => !touched(m)),
                  ...(current.marks ?? []).filter(touched),
                ],
              }
            : {}),
        };
      };
      changeShows((prev) => prev.map((s) => (s.id === id ? withChange(s) : s)));

      const save = showSaves.current.then(async () => {
        try {
          const result = await api.updateShow(id, enriched, baseProgressVersion, marks);
          // Another device's newer edit of a mark stands, so show it.
          if (result.refusedMarks) await refetch();
          return true;
        } catch (e) {
          const refused = (e as { error?: unknown })?.error;
          if (refused === "stale show progress version" || refused === "stale show watch later") {
            toast.info(
              `"${current?.title ?? "This show"}" was updated on another device, so this change was rejected.`,
            );
            await refetch();
            return false;
          }
          if (refused === "Show not found") {
            toast.info(
              `"${current?.title ?? "This show"}" was deleted on another device, so this change wasn't saved.`,
            );
            await refetch();
            return false;
          }
          console.error("updateShow failed, refetching", e);
          changeShows((prev) => prev.map((s) => (s.id === id ? withoutChange(s) : s)));
          toast.error(`Failed to save the change to "${current?.title ?? "this show"}".`);
          await refetch();
          return false;
        }
      });
      showSaves.current = save.then(() => undefined);
      return save;
    },
    [refetch, changeShows, toast],
  );

  const updateProgress = useCallback(
    (id: string, updates: ShowUpdate, marks: EpisodeMarkLike[] = []) => {
      const current = rawShowsRef.current.find((s) => s.id === id);
      const saved = updateShow(id, updates, marks);
      // Only what the change wrote. Where it set lastWatchedAt without naming
      // it, that goes back too, so the undo reverts the sort position.
      const setsLastWatched =
        updates.currentEpisode !== undefined ||
        updates.isArchived === 1 ||
        marks.some((mark) => mark.state === "watched");
      const restored = restoredMarks(current?.marks, marks);
      const restoresWatched = restored.some((mark) => mark.state === "watched");
      const undo = () => {
        if (!current) return;
        const before: ShowUpdate = Object.fromEntries(
          Object.keys(updates).map((key) => [key, current[key as keyof Show]]),
        );
        if (setsLastWatched || restoresWatched) before.lastWatchedAt = current.lastWatchedAt;
        // Undo only a change that was saved. If the server refused it, the
        // page already shows the other device's progress, and writing the
        // earlier position would wind that back.
        void saved.then((ok) => (ok ? updateShow(id, before, restored) : undefined));
      };
      return { saved, undo };
    },
    [updateShow],
  );

  // A failed delete puts back only the show it removed, so it undoes no
  // change made to another show meanwhile.
  const deleteShow = useCallback(
    async (id: string): Promise<boolean> => {
      const at = rawShowsRef.current.findIndex((s) => s.id === id);
      const removed = rawShowsRef.current[at];
      changeShows((prev) => prev.filter((s) => s.id !== id));
      try {
        await api.deleteShow(id);
        return true;
      } catch (e) {
        console.error("deleteShow failed, refetching", e);
        if (removed) changeShows((prev) => putBack(prev, removed, at));
        toast.error(`Failed to delete "${removed?.title ?? "the show"}".`);
        await refetch();
        return false;
      }
    },
    [refetch, changeShows, toast],
  );

  // Optimistic like the edits: the id is made here, so the show is listed
  // at once, offline too, where the add is queued and sent when the server
  // is back. Online, the refetch swaps in the server's row (same id). The
  // fields the server fills in are mirrored: no watch time yet, created
  // now, first progress version.
  const addShow = useCallback(
    async (
      input: ShowInput,
      send: (show: ShowInput & { id: string }) => Promise<unknown> = api.addShow,
    ): Promise<Show | null> => {
      const withId = { ...input, id: input.id || createLocalEntityId("show") };
      const optimistic: Show = {
        service: null,
        tmdbId: null,
        currentSeason: 1,
        currentEpisode: 0,
        status: "want-to-watch",
        posterUrl: null,
        nextEpisodeReleaseDate: null,
        lastAiredDate: null,
        totalSeasons: null,
        totalEpisodes: null,
        tmdbData: null,
        isArchived: 0,
        lastAcknowledgedEpisode: null,
        rating: null,
        suggestToOthers: 0,
        comments: null,
        ...withId,
        lastWatchedAt: null,
        createdAt: Date.now(),
        progressVersion: 1,
      };
      changeShows((prev) => [optimistic, ...prev]);
      try {
        const created = await send(withId);
        if ((created as { offline?: boolean }).offline) return optimistic;
        await refetch();
        return rawShowsRef.current.find((s) => s.id === optimistic.id) ?? optimistic;
      } catch (e) {
        console.error("addShow failed", e);
        changeShows((prev) => prev.filter((s) => s.id !== optimistic.id));
        return null;
      }
    },
    [refetch, changeShows],
  );

  const markWatched = useCallback(
    (show: AnnotatedShow): (() => void) => {
      const current = rawShowsRef.current.find((s) => s.id === show.id) ?? show;
      // Becoming caught up, or watching a special, changes what is set aside
      // (utils.ts, getProgressRecord); the undo puts it back too.
      const acknowledgement: ShowUpdate = getWatchedRecord(current);
      const choice = getWatchedChoice(current);
      if (choice) {
        const { marks } = applyChoices(current, [choice]);
        return updateProgress(
          show.id,
          { status: "watching", isArchived: 0, ...acknowledgement },
          changedMarks(current.marks, marks),
        ).undo;
      }
      const progress = getWatchedProgressUpdate(current);
      return updateProgress(show.id, {
        currentEpisode: progress.currentEpisode,
        currentSeason: progress.currentSeason,
        status: progress.status,
        isArchived: 0,
        ...acknowledgement,
      }).undo;
    },
    [updateProgress],
  );

  const restore = useCallback(
    async (show: AnnotatedShow) => {
      await updateShow(show.id, { isArchived: 0, status: "want-to-watch" });
    },
    [updateShow],
  );

  const dismissNotification = useCallback(
    async (show: AnnotatedShow, season: number, episode: number) => {
      await updateShow(show.id, { lastAcknowledgedEpisode: `S${season}E${episode}` });
    },
    [updateShow],
  );

  // --- Source mutators (optimistic) ---

  // Like changeShows, for the source list.
  const changeSources = useCallback(
    (next: Source[] | ((prev: Source[]) => Source[])) => {
      setSources(next);
      saveOfflineCopy("/api/sources", sourcesRef.current);
    },
    [setSources],
  );

  // Source saves go out one at a time, as show saves do, so overlapping
  // changes reach the server in the order they were made.
  const sourceSaves = useRef<Promise<void>>(Promise.resolve());
  const queueSourceSave = useCallback(<T,>(save: () => Promise<T>): Promise<T> => {
    const queued = sourceSaves.current.then(save);
    sourceSaves.current = queued.then(
      () => undefined,
      () => undefined,
    );
    return queued;
  }, []);

  // Each mutator builds on the latest list (sourcesRef), and a failed save
  // undoes only its own change, so neither winds back another change made
  // while it was in flight.

  // Shown before the server answers, as addShow is: offline the request is
  // queued and the refetch reads back the saved list, so a source added
  // only on the server's reply would not appear until the queue was sent.
  const addSource = useCallback(
    async (input: SourceInput): Promise<Source | null> => {
      const optimistic: Source = {
        isActive: 1,
        networkName: null,
        aliasForSourceId: null,
        providedBySourceId: null,
        suspendedAt: null,
        ...input,
        id: input.id || createLocalEntityId("source"),
      };
      changeSources((prev) => [...prev, optimistic]);
      try {
        const created = await queueSourceSave(() => api.addSource(optimistic));
        if ((created as { offline?: boolean }).offline) return optimistic;
        await refetch();
        return created as Source;
      } catch (e) {
        console.error("addSource failed", e);
        changeSources((prev) => prev.filter((s) => s.id !== optimistic.id));
        return null;
      }
    },
    [refetch, changeSources, queueSourceSave],
  );

  const updateSource = useCallback(
    async (seen: Source, changes: SourceUpdate) => {
      const { updates, baseVersions, after } = sourceEdit(seen, changes);
      if (Object.keys(updates).length === 0) return;
      const before = sourcesRef.current.find((s) => s.id === seen.id);
      changeSources((prev) => prev.map((s) => (s.id === seen.id ? after : s)));
      try {
        // The server's row, whose versions are right where the source
        // already held part of the change (another device suspended it too).
        const saved = (await queueSourceSave(() =>
          api.updateSource(seen.id, updates, baseVersions),
        )) as {
          source?: Source;
        };
        if (saved.source) {
          const row = saved.source;
          changeSources((list) => list.map((s) => (s.id === row.id ? row : s)));
        }
      } catch (e) {
        if (Object.values(STALE_SOURCE_VERSION).includes((e as { error?: string })?.error ?? "")) {
          toast.info(`"${seen.name}" was updated on another device, so this change was rejected.`);
          await refetch();
          return;
        }
        if ((e as { error?: string })?.error === "Source not found") {
          toast.info(`"${seen.name}" was deleted on another device, so this change wasn't saved.`);
          await refetch();
          return;
        }
        console.error("updateSource failed, refetching", e);
        if (before) changeSources((prev) => putBackRow(prev, before));
        toast.error(`Failed to save the change to "${seen.name}".`);
        await refetch();
      }
    },
    [refetch, changeSources, queueSourceSave, toast],
  );

  const deleteSource = useCallback(
    async (id: string) => {
      const at = sourcesRef.current.findIndex((s) => s.id === id);
      const removed = sourcesRef.current[at];
      changeSources((prev) => prev.filter((s) => s.id !== id));
      try {
        await queueSourceSave(() => api.deleteSource(id));
      } catch (e) {
        console.error("deleteSource failed, refetching", e);
        if (removed) changeSources((prev) => putBack(prev, removed, at));
        toast.error(`Failed to delete "${removed?.name ?? "the source"}".`);
        await refetch();
      }
    },
    [refetch, changeSources, queueSourceSave, toast],
  );

  const profileId = activeProfile?.id;
  const refresh = useCallback(async () => {
    if (!profileId) return;
    await api.refreshShows({ all: true });
    await refetch();
  }, [profileId, refetch]);
  const refreshIfDue = useCallback(async () => {
    if (!profileId) return;
    const { updatedCount } = await api.refreshShows();
    if (updatedCount > 0) await refetch();
  }, [profileId, refetch]);

  const value = useMemo<LibraryContextType>(
    () => ({
      shows,
      sources,
      loading,
      error,
      refetch,
      refresh,
      refreshIfDue,
      addShow,
      updateShow,
      updateProgress,
      deleteShow,
      markWatched,
      restore,
      dismissNotification,
      addSource,
      updateSource,
      deleteSource,
    }),
    [
      shows,
      sources,
      loading,
      error,
      refetch,
      refresh,
      refreshIfDue,
      addShow,
      updateShow,
      updateProgress,
      deleteShow,
      markWatched,
      restore,
      dismissNotification,
      addSource,
      updateSource,
      deleteSource,
    ],
  );

  return <LibraryContext.Provider value={value}>{children}</LibraryContext.Provider>;
}

export function useLibrary(): LibraryContextType {
  const ctx = useContext(LibraryContext);
  if (!ctx) throw new Error("useLibrary must be used within LibraryProvider");
  return ctx;
}
