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

import React, { createContext, useContext, useEffect, useState, useCallback, useMemo, useRef } from 'react';
import { useToast } from './ToastContext';
import { useAuth } from './AuthContext';
import { api } from './api';
import {
  addLocalShow,
  addLocalSource,
  deleteLocalShow,
  deleteLocalSource,
  ensureLocalLibrarySeeded,
  getLocalLibrarySnapshot,
  syncLocalLibrary,
  updateLocalShow,
  updateLocalSource,
} from './localLibrarySync';
import { getWatchedProgressUpdate } from './utils';
import { getEffectiveActive } from './sourceGraph';
import { annotateShows, type AnnotatedShow } from './libraryGroups';
import type { Show, ShowInput, ShowUpdate, Source, SourceInput, SourceUpdate } from './types';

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
  // refetch. Used by the "refresh" buttons on the home page.
  refresh: () => Promise<void>;

  // --- Show mutators ---
  addShow: (input: ShowInput) => Promise<Show | null>;
  // Resolves false if the change was not saved (and was rolled back).
  updateShow: (id: string, updates: ShowUpdate) => Promise<boolean>;
  deleteShow: (id: string) => Promise<void>;
  // Bumps episode/season; rolls into the next aired season when
  // the current one is exhausted; flips status to 'caught-up' when
  // there is no next season available. Mirrors the calculation
  // previously inlined in WatchNow.markWatched. Returns this click's
  // undo; the save itself continues in the background.
  markWatched: (show: AnnotatedShow) => () => void;
  // Un-archive: clears `isArchived` and sets status back to 'watching'.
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
    rawShowsRef.current = typeof next === 'function' ? next(rawShowsRef.current) : next;
    setRawShowsState(rawShowsRef.current);
  }, []);
  // Show saves go out one at a time so the server sees them in click
  // order; otherwise a later click could arrive first and make the
  // earlier one look stale.
  const showSaves = useRef<Promise<void>>(Promise.resolve());
  const [sources, setSources] = useState<Source[]>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<Error | null>(null);

  const shouldUseLocalLibrary = useMemo(() => {
    return localStorage.getItem('mytv_local_first_library') === '1';
  }, []);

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

      if (shouldUseLocalLibrary) {
        await ensureLocalLibrarySeeded(activeProfile.id, async () => {
          const [serverShows, serverSources] = await Promise.all([api.getShows(), api.getSources()]);
          return {
            shows: Array.isArray(serverShows) ? serverShows : [],
            sources: Array.isArray(serverSources) ? serverSources : [],
          };
        });

        await syncLocalLibrary(activeProfile.id);
        const snapshot = getLocalLibrarySnapshot(activeProfile.id);
        setRawShows(Array.isArray(snapshot.shows) ? snapshot.shows : []);
        setSources(Array.isArray(snapshot.sources) ? snapshot.sources : []);
        return;
      }

      const [showsData, sourcesData] = await Promise.all([api.getShows(), api.getSources()]);
      setRawShows(Array.isArray(showsData) ? showsData : []);
      setSources(Array.isArray(sourcesData) ? sourcesData : []);
    } catch (e) {
      console.error('Library fetch failed', e);
      setError(e instanceof Error ? e : new Error(String(e)));
    } finally {
      setLoading(false);
    }
  }, [activeProfile, shouldUseLocalLibrary]);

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
    window.addEventListener('mytv-force-refresh-data', handler);
    return () => window.removeEventListener('mytv-force-refresh-data', handler);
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
      if (enriched.lastWatchedAt === undefined && (enriched.currentEpisode !== undefined || enriched.currentSeason !== undefined || enriched.isArchived === 1)) {
        enriched.lastWatchedAt = Date.now();
      }
      const changesProgress = enriched.currentEpisode !== undefined || enriched.currentSeason !== undefined;
      const baseProgressVersion = changesProgress ? current?.progressVersion : undefined;
      // The server bumps progressVersion by one on a progress change, so
      // the next click's base matches what the server will hold.
      const optimistic = baseProgressVersion == null ? enriched : { ...enriched, progressVersion: baseProgressVersion + 1 };
      setRawShows((prev) => prev.map((s) => (s.id === id ? { ...s, ...optimistic } : s)));

      const save = showSaves.current.then(async () => {
        try {
          if (shouldUseLocalLibrary && activeProfile) {
            updateLocalShow(activeProfile.id, id, enriched);
            await syncLocalLibrary(activeProfile.id);
            return true;
          }
          await api.updateShow(id, enriched, baseProgressVersion);
          return true;
        } catch (e) {
          if ((e as { error?: unknown })?.error === 'stale show progress version') {
            toast.info(`"${current?.title ?? 'This show'}" was updated on another device, so this change wasn't saved. Showing the latest.`);
            await refetch();
            return false;
          }
          console.error('updateShow failed, refetching', e);
          setRawShows(previous);
          await refetch();
          return false;
        }
      });
      showSaves.current = save.then(() => undefined);
      return save;
    },
    [activeProfile, refetch, setRawShows, shouldUseLocalLibrary, toast],
  );

  const deleteShow = useCallback(
    async (id: string) => {
      const previous = rawShows;
      setRawShows((prev) => prev.filter((s) => s.id !== id));
      try {
        if (shouldUseLocalLibrary && activeProfile) {
          deleteLocalShow(activeProfile.id, id);
          await syncLocalLibrary(activeProfile.id);
          return;
        }
        await api.deleteShow(id);
      } catch (e) {
        console.error('deleteShow failed, refetching', e);
        setRawShows(previous);
        await refetch();
      }
    },
    [activeProfile, rawShows, refetch, shouldUseLocalLibrary],
  );

  // Adds aren't optimistic — the server assigns the id, and
  // forecasting it would just complicate temp-id replacement. Refetch
  // on success picks up the canonical row.
  const addShow = useCallback(
    async (input: ShowInput): Promise<Show | null> => {
      try {
        if (shouldUseLocalLibrary && activeProfile) {
          const created = addLocalShow(activeProfile.id, input);
          await syncLocalLibrary(activeProfile.id);
          const snapshot = getLocalLibrarySnapshot(activeProfile.id);
          setRawShows(Array.isArray(snapshot.shows) ? snapshot.shows : []);
          return created;
        }
        const created = await api.addShow(input);
        await refetch();
        return created as Show;
      } catch (e) {
        console.error('addShow failed', e);
        return null;
      }
    },
    [activeProfile, refetch, shouldUseLocalLibrary],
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
      await updateShow(show.id, { isArchived: 0, status: 'watching' });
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

  const addSource = useCallback(
    async (input: SourceInput): Promise<Source | null> => {
      try {
        if (shouldUseLocalLibrary && activeProfile) {
          const created = addLocalSource(activeProfile.id, input);
          await syncLocalLibrary(activeProfile.id);
          const snapshot = getLocalLibrarySnapshot(activeProfile.id);
          setSources(Array.isArray(snapshot.sources) ? snapshot.sources : []);
          return created;
        }
        const created = await api.addSource(input);
        await refetch();
        return created as Source;
      } catch (e) {
        console.error('addSource failed', e);
        return null;
      }
    },
    [activeProfile, refetch, shouldUseLocalLibrary],
  );

  const updateSource = useCallback(
    async (id: string, updates: SourceUpdate) => {
      const previous = sources;
      setSources((prev) => prev.map((s) => (s.id === id ? { ...s, ...updates } : s)));
      try {
        if (shouldUseLocalLibrary && activeProfile) {
          updateLocalSource(activeProfile.id, id, updates);
          await syncLocalLibrary(activeProfile.id);
          return;
        }
        await api.updateSource(id, updates);
      } catch (e) {
        console.error('updateSource failed, refetching', e);
        setSources(previous);
        await refetch();
      }
    },
    [activeProfile, refetch, shouldUseLocalLibrary, sources],
  );

  const deleteSource = useCallback(
    async (id: string) => {
      const previous = sources;
      setSources((prev) => prev.filter((s) => s.id !== id));
      try {
        if (shouldUseLocalLibrary && activeProfile) {
          deleteLocalSource(activeProfile.id, id);
          await syncLocalLibrary(activeProfile.id);
          return;
        }
        await api.deleteSource(id);
      } catch (e) {
        console.error('deleteSource failed, refetching', e);
        setSources(previous);
        await refetch();
      }
    },
    [activeProfile, refetch, shouldUseLocalLibrary, sources],
  );

  const refresh = useCallback(async () => {
    await api.refreshShows();
    await refetch();
  }, [refetch]);

  const value = useMemo<LibraryContextType>(
    () => ({
      shows,
      sources,
      loading,
      error,
      refetch,
      refresh,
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
    [shows, sources, loading, error, refetch, refresh, addShow, updateShow, deleteShow, markWatched, restore, dismissNotification, addSource, updateSource, deleteSource],
  );

  return <LibraryContext.Provider value={value}>{children}</LibraryContext.Provider>;
}

export function useLibrary(): LibraryContextType {
  const ctx = useContext(LibraryContext);
  if (!ctx) throw new Error('useLibrary must be used within LibraryProvider');
  return ctx;
}
