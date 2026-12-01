/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Shared library state for shows + sources.
//
// Background: before this context existed, every page that displayed
// shows (WatchNow, ShowList, RecList, AddShowModal, ShareModal, ...)
// independently fetched shows and sources, computed `isSuspended`
// from the cross-reference, listened for `mytv-force-refresh-data`,
// and re-fetched the entire list after every mutation. The two
// flagship pages were effectively two parallel applications coupled
// only by a string event name.
//
// LibraryContext owns shows + sources for the active profile. Pages
// consume `useLibrary()` and render off shared state. Mutators apply
// optimistic local updates and reconcile with a refetch on failure
// — so a `markWatched` no longer triggers a round-trip refetch on
// success and the UI stays snappy.
//
// `mytv-force-refresh-data` should only be subscribed to in this
// file. The event still fires from `api.processSyncQueue()` after
// the offline write queue flushes; we re-fetch to surface the
// reconciled server state.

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
import { createDailyRefresh } from "./dailyRefresh";
import { api, saveOfflineCopy } from "./api";
import { getWatchedProgressUpdate, todayCalendarDate } from "./utils";
import { getEffectiveActive } from "./sourceGraph";
import { annotateShows, type AnnotatedShow } from "./libraryGroups";
import { createLocalEntityId } from "./syncOperations";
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
  // TMDB metadata resync (calls /api/shows/refresh) followed by a
  // refetch, whenever asked. Used by Settings' Refresh.
  refresh: () => Promise<void>;
  // The same, only when the profile has not had today's (dailyRefresh.ts).
  refreshIfDue: () => Promise<void>;

  // --- Show mutators ---
  addShow: (input: ShowInput) => Promise<Show | null>;
  // Resolves false if the change was not saved (and was rolled back).
  updateShow: (id: string, updates: ShowUpdate) => Promise<boolean>;
  deleteShow: (id: string) => Promise<void>;
  // Bumps episode/season; rolls into the next aired season when
  // the current one is exhausted, and marks the show watching. Mirrors the calculation
  // previously inlined in WatchNow.markWatched. Returns this click's
  // undo; the save itself continues in the background.
  markWatched: (show: AnnotatedShow) => () => void;
  // Un-archive: clears `isArchived` and sets status to 'want-to-watch',
  // because unarchiving shows interest and not a decision to start.
  restore: (show: AnnotatedShow) => Promise<void>;
  // Records the latest aired episode as acknowledged so the show
  // stops surfacing as a "New Release" until something newer airs.
  dismissNotification: (show: AnnotatedShow, season: number, episode: number) => Promise<void>;

  // --- Source mutators ---
  addSource: (input: SourceInput) => Promise<Source | null>;
  updateSource: (id: string, updates: SourceUpdate) => Promise<void>;
  deleteSource: (id: string) => Promise<void>;
}

const LibraryContext = createContext<LibraryContextType | undefined>(undefined);

// Outside the provider, so a refresh still running is joined after a remount.
const dailyRefresh = createDailyRefresh({
  read: (key) => localStorage.getItem(key),
  write: (key, day) => localStorage.setItem(key, day),
  today: () => todayCalendarDate(),
  elapsed: () => performance.now(),
});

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
  const [sources, setSources] = useState<Source[]>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<Error | null>(null);

  // Annotated view derived from raw state — auto-recomputes when
  // either shows or sources change, so toggling a source's
  // `isActive` instantly re-derives `isSuspended` for every show.
  const shows = useMemo(() => annotateShows(rawShows, sources), [rawShows, sources]);

  const refetch = useCallback(async () => {
    if (!activeProfile) {
      setRawShows([]);
      setSources([]);
      setLoading(false);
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
      setLoading(false);
    }
  }, [activeProfile]);

  // Refetch when the active profile changes.
  useEffect(() => {
    setLoading(true);
    refetch();
  }, [refetch]);

  // Single subscription to the offline-queue's "I just flushed,
  // please reconcile" event. No other component should listen.
  useEffect(() => {
    const handler = () => {
      refetch();
    };
    window.addEventListener("mytv-force-refresh-data", handler);
    return () => window.removeEventListener("mytv-force-refresh-data", handler);
  }, [refetch]);

  // --- Show mutators (optimistic) ---

  const updateShow = useCallback(
    async (id: string, updates: ShowUpdate): Promise<boolean> => {
      const previous = rawShowsRef.current;
      const current = previous.find((s) => s.id === id);
      // Mirror the server's PATCH rule (server/routes/shows.ts): when
      // `currentEpisode` / `currentSeason` / `isArchived=1` changes,
      // `lastWatchedAt` is bumped to now. We replicate that here so the
      // optimistic local state matches what the server will eventually
      // return. Without this, the WatchNow "Available Now" sort uses a
      // stale `lastWatchedAt` until the next refetch, and the order
      // visibly shifts when the daily refresh / queue flush reconciles
      // the real timestamp. An explicit `lastWatchedAt` in `updates`
      // (e.g., the undo snapshot, or `startWatchingNewRelease`) wins.
      const enriched: ShowUpdate = { ...updates };
      if (
        enriched.lastWatchedAt === undefined &&
        (enriched.currentEpisode !== undefined ||
          enriched.currentSeason !== undefined ||
          enriched.isArchived === 1)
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
      changeShows((prev) => prev.map((s) => (s.id === id ? { ...s, ...optimistic } : s)));

      const save = showSaves.current.then(async () => {
        try {
          await api.updateShow(id, enriched, baseProgressVersion);
          return true;
        } catch (e) {
          const refused = (e as { error?: unknown })?.error;
          if (refused === "stale show progress version" || refused === "stale show watch later") {
            toast.info(
              `"${current?.title ?? "This show"}" was updated on another device, so this change wasn't saved. Showing the latest.`,
            );
            await refetch();
            return false;
          }
          console.error("updateShow failed, refetching", e);
          changeShows(previous);
          await refetch();
          return false;
        }
      });
      showSaves.current = save.then(() => undefined);
      return save;
    },
    [refetch, changeShows, toast],
  );

  const deleteShow = useCallback(
    async (id: string) => {
      const previous = rawShows;
      changeShows((prev) => prev.filter((s) => s.id !== id));
      try {
        await api.deleteShow(id);
      } catch (e) {
        console.error("deleteShow failed, refetching", e);
        changeShows(previous);
        await refetch();
      }
    },
    [rawShows, refetch, changeShows],
  );

  // Optimistic like the edits: the id is made here, so the show is listed
  // at once, offline too, where the add is queued and sent when the server
  // is back. Online, the refetch swaps in the server's row (same id). The
  // fields the server fills in are mirrored: no watch time yet, created
  // now, first progress version.
  const addShow = useCallback(
    async (input: ShowInput): Promise<Show | null> => {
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
        const created = await api.addShow(withId);
        if ((created as { offline?: boolean }).offline) return optimistic;
        await refetch();
        return created as Show;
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
      const progress = getWatchedProgressUpdate(current);

      const saved = updateShow(show.id, {
        currentEpisode: progress.currentEpisode,
        currentSeason: progress.currentSeason,
        status: progress.status,
        isArchived: 0,
      });

      // Capture lastWatchedAt explicitly so undo reverts the sort
      // position too. Without it, updateShow's optimistic rule bumps
      // lastWatchedAt to now and the show stays at the top of
      // Available Now after the undo.
      const before: ShowUpdate = {
        currentSeason: current.currentSeason,
        currentEpisode: current.currentEpisode,
        status: current.status,
        isArchived: current.isArchived,
        lastWatchedAt: current.lastWatchedAt,
      };
      // Undo only a click that was saved. If the server refused it, the
      // page already shows the other device's progress, and writing the
      // pre-click position would wind that back.
      return () => {
        void saved.then((ok) => (ok ? updateShow(show.id, before) : undefined));
      };
    },
    [updateShow],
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
  const changeSources = useCallback((next: Source[]) => {
    setSources(next);
    saveOfflineCopy("/api/sources", next);
  }, []);

  const addSource = useCallback(
    async (input: SourceInput): Promise<Source | null> => {
      try {
        const created = await api.addSource(input);
        await refetch();
        return created as Source;
      } catch (e) {
        console.error("addSource failed", e);
        return null;
      }
    },
    [refetch],
  );

  const updateSource = useCallback(
    async (id: string, updates: SourceUpdate) => {
      const previous = sources;
      changeSources(sources.map((s) => (s.id === id ? { ...s, ...updates } : s)));
      try {
        await api.updateSource(id, updates);
      } catch (e) {
        console.error("updateSource failed, refetching", e);
        changeSources(previous);
        await refetch();
      }
    },
    [refetch, sources, changeSources],
  );

  const deleteSource = useCallback(
    async (id: string) => {
      const previous = sources;
      changeSources(sources.filter((s) => s.id !== id));
      try {
        await api.deleteSource(id);
      } catch (e) {
        console.error("deleteSource failed, refetching", e);
        changeSources(previous);
        await refetch();
      }
    },
    [refetch, sources, changeSources],
  );

  // A refresh the server was too slow to answer is queued rather than
  // failed (api.ts) and counts as done: the queue sends it again.
  const profileId = activeProfile?.id;
  const refreshNow = useCallback(async () => {
    await api.refreshShows();
    await refetch();
  }, [refetch]);
  const refresh = useCallback(async () => {
    if (profileId) await dailyRefresh.run(profileId, refreshNow);
  }, [profileId, refreshNow]);
  const refreshIfDue = useCallback(async () => {
    if (profileId) await dailyRefresh.runIfDue(profileId, refreshNow);
  }, [profileId, refreshNow]);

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
