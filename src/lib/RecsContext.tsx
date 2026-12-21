/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Shared recs, contacts and inbox state: the social half of the app,
// alongside LibraryContext's shows and sources.
//
// RecsContext holds the one copy of all three lists for the active
// profile. It outlives the tabs, which unmount on switch, so going back to
// Recs shows the lists at once rather than a loading flash, and RecList,
// ContactSheet and ShareModal share one contacts list. Consumers read via
// `useRecs()` and call its mutators, which update the shared copy first
// and refetch on failure, as LibraryContext's do.
// Accepting a recommendation lists the new show through the Library's
// `addShow`, and accepting a pending share triggers `refetchLibrary`,
// because both create rows on the library side.
//
// Like LibraryContext, it refetches on `mytv-force-refresh-data` after the
// offline queue replays, to show what the server made of queued changes to
// recs and contacts (see LibraryContext for where the event comes from).

import React, {
  createContext,
  useCallback,
  useContext,
  useEffect,
  useMemo,
  useRef,
  useState,
} from "react";
import { useAuth } from "./AuthContext";
import { useLibrary } from "./LibraryContext";
import { api, saveOfflineCopy } from "./api";
import { createLocalEntityId } from "./offlineQueue";
import { putBack, putBackRow } from "./listRollback";
import { useToast } from "./ToastContext";
import type {
  Contact,
  ContactInput,
  Recommendation,
  RecommendationInput,
  RecommendationUpdate,
} from "./types";
import type { MediaType } from "./titleIdentity";
import {
  recommenderId,
  type RecommenderEntry,
  type RecommenderParentKind,
  type RecommenderRow,
} from "./recommenders";

// Pending-inbox row from /api/share/inbox. The route joins
// pending_recommendations with the sender's profile name and
// enriches each row with the referenced shows, so the on-the-wire
// shape is wider than a single table row. We keep it loosely typed
// because the only fields the UI reads are id, sentAt, senderName,
// shows[], and recommendationIds.
export interface PendingRecommendation {
  id: string;
  sentAt: number;
  senderProfileId: string;
  senderName: string;
  // The shows as sent. `existing` is what the profile already has that the
  // accept will skip the show for, or null when it will be imported.
  shows: Array<{
    title: string;
    posterUrl: string | null;
    service: string | null;
    mediaType: MediaType;
    tmdbId: number | null;
    existing: "watching" | "archived" | "recommendation" | null;
  }>;
}

interface RecsContextType {
  recs: Recommendation[];
  contacts: Contact[];
  // Who recommended each show and recommendation (src/lib/recommenders.ts).
  recommenders: RecommenderRow[];
  pendingRecommendations: PendingRecommendation[];
  // Dot count for the nav indicator: pending recs that arrived since
  // the user last viewed the inbox.
  pendingDotCount: number;
  loading: boolean;
  error: Error | null;

  refetch: () => Promise<void>;

  // --- Recommendation mutators ---
  addRecommendation: (input: RecommendationInput) => Promise<Recommendation | null>;
  // Resolves false if the change was not saved (and was rolled back).
  updateRecommendation: (id: string, updates: RecommendationUpdate) => Promise<boolean>;
  deleteRecommendation: (id: string) => Promise<void>;
  // Fetches and stores TMDB details for a recommendation that has none,
  // for its card's details line. Failures are quiet; the card stays bare.
  fillRecommendationDetails: (id: string) => Promise<void>;
  // Promotes a recommendation to a show, which is listed in the Library at
  // once, offline too, where the accept is queued. Returns the new show's
  // id, or null on failure.
  // `service` is the source the show will be watched on, or null for none.
  acceptRecommendation: (id: string, service: string | null) => Promise<string | null>;

  // --- Recommender mutators ---
  // A parent's people, oldest first, each named by the friend's current
  // name when linked.
  recommendersFor: (parentKind: RecommenderParentKind, parentId: string) => RecommenderRow[];
  // Saves a parent's whole "Recommended by" list.
  saveRecommenders: (
    parentKind: RecommenderParentKind,
    parentId: string,
    entries: RecommenderEntry[],
  ) => Promise<void>;
  // Links rows to a friend, or with null keeps each as its name.
  relinkRecommenders: (ids: string[], contactId: string | null) => Promise<void>;

  // --- Contact mutators ---
  addContact: (input: ContactInput) => Promise<Contact | null>;
  updateContact: (id: string, updates: { name: string }) => Promise<void>;
  deleteContact: (id: string) => Promise<void>;

  // --- Pending-inbox mutators ---
  // Returns how many were imported and how many skipped as duplicates.
  // Both throw when the server can't be reached (ServerUnreachableError) or
  // refuses, for example because the send was handled elsewhere; the list
  // is refetched first.
  acceptPendingRecommendation: (
    id: string,
  ) => Promise<{ importedCount: number; skippedCount: number }>;
  declinePendingRecommendation: (id: string) => Promise<void>;
  // Stamps "now" into the per-profile last-seen threshold so the nav
  // dot clears. Called from App.tsx when the user navigates to the
  // Recs tab.
  markPendingSeen: () => void;
}

const RecsContext = createContext<RecsContextType | undefined>(undefined);

function thresholdKey(profileId: string | undefined): string | null {
  return profileId ? `mytv_last_seen_pending_${profileId}` : null;
}

// Epoch milliseconds of the last Recs visit; 0 when never visited.
function readThreshold(profileId: string | undefined): number {
  const key = thresholdKey(profileId);
  const value = key ? Number(localStorage.getItem(key)) : 0;
  return Number.isFinite(value) ? value : 0;
}

function writeThreshold(profileId: string | undefined, value: number): void {
  const key = thresholdKey(profileId);
  if (!key) return;
  localStorage.setItem(key, String(value));
}

// How long a recommendation whose details could not be fetched waits
// before its card asks again (Flutter's `RecommendationDetailsFiller`
// waits as long).
const DETAILS_RETRY_AFTER_MS = 5 * 60 * 1000;

// A list loaded from `path`. `set` is for loads from the server, whose
// request saves its own answer; `change` is for changes made on this page,
// and also saves the list as the offline copy so a reload while offline
// still shows them. Both read the latest list, not the rendered one.
function useSavedList<T>(path: string) {
  const [list, setList] = useState<T[]>([]);
  const ref = useRef<T[]>([]);
  const set = useCallback((next: T[] | ((prev: T[]) => T[])) => {
    ref.current = typeof next === "function" ? next(ref.current) : next;
    setList(ref.current);
  }, []);
  const change = useCallback(
    (next: T[] | ((prev: T[]) => T[])) => {
      set(next);
      saveOfflineCopy(path, ref.current);
    },
    [path, set],
  );
  return [list, set, change, ref] as const;
}

export function RecsProvider({ children }: { children: React.ReactNode }) {
  const { activeProfile } = useAuth();
  const { refetch: refetchLibrary, addShow } = useLibrary();
  const toast = useToast();
  const [recs, setRecs, changeRecs, recsRef] = useSavedList<Recommendation>("/api/recommendations");
  const [contacts, setContacts, changeContacts, contactsRef] =
    useSavedList<Contact>("/api/contacts");
  const [recommenders, setRecommenders, changeRecommenders, recommendersRef] =
    useSavedList<RecommenderRow>("/api/recommenders");
  // The inbox is not kept offline, so it has no saved copy; the ref is for
  // a decline that fails, as useSavedList's.
  const [pendingRecommendations, setPendingState] = useState<PendingRecommendation[]>([]);
  const pendingRef = useRef<PendingRecommendation[]>([]);
  const setPendingRecommendations = useCallback(
    (
      next: PendingRecommendation[] | ((prev: PendingRecommendation[]) => PendingRecommendation[]),
    ) => {
      pendingRef.current = typeof next === "function" ? next(pendingRef.current) : next;
      setPendingState(pendingRef.current);
    },
    [],
  );
  // Mirror the localStorage threshold in React state so the derived
  // dot count re-renders when the threshold changes (e.g., after
  // markPendingSeen()).
  const [pendingSeenThreshold, setPendingSeenThreshold] = useState<number>(() =>
    readThreshold(activeProfile?.id),
  );
  // The profile the lists were last loaded for, as in LibraryContext.
  const [loadedFor, setLoadedFor] = useState<string | null>();
  const loading = loadedFor !== (activeProfile?.id ?? null);
  const [error, setError] = useState<Error | null>(null);

  const pendingDotCount = useMemo(() => {
    return pendingRecommendations.filter((p) => p.sentAt > pendingSeenThreshold).length;
  }, [pendingRecommendations, pendingSeenThreshold]);

  const refetch = useCallback(async () => {
    if (!activeProfile) {
      setRecs([]);
      setContacts([]);
      setRecommenders([]);
      setPendingRecommendations([]);
      setLoadedFor(null);
      return;
    }
    try {
      setError(null);
      const [recsData, contactsData, recommendersData, pendingData] = await Promise.all([
        api.getRecommendations(),
        api.getContacts(),
        api.getRecommenders(),
        api.getPendingRecommendations(),
      ]);
      setRecs(Array.isArray(recsData) ? recsData : []);
      setContacts(Array.isArray(contactsData) ? contactsData : []);
      setRecommenders(Array.isArray(recommendersData) ? recommendersData : []);
      setPendingRecommendations(Array.isArray(pendingData) ? pendingData : []);
    } catch (e) {
      console.error("Recs fetch failed", e);
      setError(e instanceof Error ? e : new Error(String(e)));
    } finally {
      setLoadedFor(activeProfile.id);
    }
  }, [activeProfile]);

  // Refetch when the active profile changes; also rehydrate the
  // per-profile last-seen threshold from localStorage.
  useEffect(() => {
    setPendingSeenThreshold(readThreshold(activeProfile?.id));
    refetch();
  }, [refetch, activeProfile?.id]);

  // Offline-queue flush — same event LibraryContext subscribes to,
  // since recs / contacts mutations can also be offline-queued.
  useEffect(() => {
    const handler = () => {
      refetch();
    };
    window.addEventListener("mytv-force-refresh-data", handler);
    return () => window.removeEventListener("mytv-force-refresh-data", handler);
  }, [refetch]);

  // Offline, the inbox is the last list fetched. Reload it when the server
  // is back, so sends handled elsewhere meanwhile drop out.
  useEffect(() => {
    const handler = (event: Event) => {
      if ((event as CustomEvent<{ reachable: boolean }>).detail?.reachable) refetch();
    };
    window.addEventListener("server-reachable-status", handler);
    return () => window.removeEventListener("server-reachable-status", handler);
  }, [refetch]);

  const markPendingSeen = useCallback(() => {
    const now = Date.now();
    writeThreshold(activeProfile?.id, now);
    setPendingSeenThreshold(now);
  }, [activeProfile?.id]);

  // --- Recommendation mutators ---

  // Adds are optimistic, as in LibraryContext: the id is made here, so the
  // recommendation is listed at once, offline too, where the add is queued.
  const addRecommendation = useCallback(
    async (input: RecommendationInput): Promise<Recommendation | null> => {
      const optimistic: Recommendation = {
        notes: null,
        service: null,
        tmdbId: null,
        posterUrl: null,
        tmdbData: null,
        ...input,
        id: input.id || createLocalEntityId("recommendation"),
        createdAt: Date.now(),
      };
      changeRecs((prev) => [optimistic, ...prev]);
      try {
        const created = await api.addRecommendation({ ...input, id: optimistic.id });
        if ((created as { offline?: boolean }).offline) return optimistic;
        await refetch();
        return created;
      } catch (e) {
        console.error("addRecommendation failed", e);
        changeRecs((prev) => prev.filter((r) => r.id !== optimistic.id));
        return null;
      }
    },
    [refetch, changeRecs],
  );

  const updateRecommendation = useCallback(
    async (id: string, updates: RecommendationUpdate): Promise<boolean> => {
      const before = recsRef.current.find((r) => r.id === id);
      if (!before) return false;
      changeRecs((prev) => prev.map((r) => (r.id === id ? { ...r, ...updates } : r)));
      try {
        await api.updateRecommendation(id, updates);
        return true;
      } catch (e) {
        console.error("updateRecommendation failed, refetching", e);
        changeRecs((prev) => putBackRow(prev, before));
        await refetch();
        return false;
      }
    },
    [refetch, changeRecs, recsRef],
  );

  const deleteRecommendation = useCallback(
    async (id: string) => {
      const at = recsRef.current.findIndex((r) => r.id === id);
      const removed = recsRef.current[at];
      changeRecs((prev) => prev.filter((r) => r.id !== id));
      try {
        await api.deleteRecommendation(id);
      } catch (e) {
        console.error("deleteRecommendation failed, refetching", e);
        if (removed) changeRecs((prev) => putBack(prev, removed, at));
        await refetch();
        throw e;
      }
    },
    [refetch, changeRecs, recsRef],
  );

  // A card asks each time it mounts (a tab switch, pull-to-refresh), so
  // a fill already running is not asked again, and one that failed waits
  // before trying again rather than asking TMDB on every redraw. Flutter's
  // `RecommendationDetailsFiller` does the same.
  const detailsInFlight = useRef(new Set<string>());
  const detailsFailedAt = useRef(new Map<string, number>());
  const fillRecommendationDetails = useCallback(
    async (id: string) => {
      if (detailsInFlight.current.has(id)) return;
      const failedAt = detailsFailedAt.current.get(id);
      if (failedAt !== undefined && Date.now() - failedAt < DETAILS_RETRY_AFTER_MS) return;
      detailsInFlight.current.add(id);
      try {
        const { tmdbData } = await api.fillRecommendationDetails(id);
        detailsFailedAt.current.delete(id);
        changeRecs((prev) => prev.map((r) => (r.id === id ? { ...r, tmdbData } : r)));
      } catch {
        // Offline, no TMDB key, or TMDB doesn't know the show.
        detailsFailedAt.current.set(id, Date.now());
      } finally {
        detailsInFlight.current.delete(id);
      }
    },
    [changeRecs],
  );

  // Lists the show as the server will make it (POST .../accept), from the
  // recommendation's details, notes and recommenders, so it appears at once,
  // offline too. Online, the Library's refetch swaps in the server's row,
  // whose details are fresh from TMDB.
  const acceptRecommendation = useCallback(
    async (id: string, service: string | null): Promise<string | null> => {
      const at = recsRef.current.findIndex((r) => r.id === id);
      const rec = recsRef.current[at];
      if (!rec) return null;
      const showId = createLocalEntityId("show");
      const isRecs = (row: RecommenderRow) =>
        row.parentKind === "recommendation" && row.parentId === id;
      const moved = recommendersRef.current.filter(isRecs);
      changeRecs((prev) => prev.filter((r) => r.id !== id));
      changeRecommenders((prev) => [
        ...prev.filter((row) => !isRecs(row)),
        ...moved.map((row) => ({
          ...row,
          id: recommenderId("show", showId, row.contactId, row.name),
          parentKind: "show" as const,
          parentId: showId,
        })),
      ]);
      const show = await addShow(
        {
          id: showId,
          title: rec.title,
          service: rec.mediaType === "movie" ? null : service,
          mediaType: rec.mediaType,
          tmdbId: rec.tmdbId,
          status: "want-to-watch",
          posterUrl: rec.posterUrl,
          tmdbData: rec.tmdbData ?? null,
          comments: rec.notes?.trim() ? rec.notes : null,
        },
        () => api.acceptRecommendation(id, showId, service),
      );
      if (show) return show.id;
      // Puts back only what this accept changed, then reads the server's.
      changeRecs((prev) => putBack(prev, rec, at));
      changeRecommenders((prev) => [
        ...prev.filter((row) => !(row.parentKind === "show" && row.parentId === showId)),
        ...moved,
      ]);
      await refetch();
      return null;
    },
    [recsRef, recommendersRef, addShow, refetch, changeRecs, changeRecommenders],
  );

  // --- Recommender mutators ---

  const recommendersFor = useCallback(
    (parentKind: RecommenderParentKind, parentId: string) => {
      const names = new Map(contacts.map((c) => [c.id, c.name]));
      return recommenders
        .filter((row) => row.parentKind === parentKind && row.parentId === parentId)
        .map((row) => ({
          ...row,
          name: (row.contactId && names.get(row.contactId)) || row.name,
        }));
    },
    [recommenders, contacts],
  );

  // Optimistic like the other edits: the rows are derived here as the
  // server derives them, so the list shows at once, offline too.
  const saveRecommenders = useCallback(
    async (parentKind: RecommenderParentKind, parentId: string, entries: RecommenderEntry[]) => {
      const now = Date.now();
      const kept = new Map<string, RecommenderRow>();
      for (const entry of entries) {
        const friend = entry.contactId
          ? contactsRef.current.find((c) => c.id === entry.contactId)
          : undefined;
        const name = (friend?.name ?? entry.name).trim();
        if (!name) continue;
        const contactId = friend?.id ?? null;
        const id = recommenderId(parentKind, parentId, contactId, name);
        const existing = recommendersRef.current.find((row) => row.id === id);
        kept.set(
          id,
          existing ?? {
            id,
            profileId: activeProfile?.id ?? "",
            parentKind,
            parentId,
            contactId,
            name,
            createdAt: now,
          },
        );
      }
      const current = recommendersRef.current.filter(
        (row) => row.parentKind === parentKind && row.parentId === parentId,
      );
      if (current.length === kept.size && current.every((row) => kept.has(row.id))) return;
      changeRecommenders((prev) => [
        ...prev.filter((row) => !(row.parentKind === parentKind && row.parentId === parentId)),
        ...kept.values(),
      ]);
      try {
        const saved = await api.setRecommenders(parentKind, parentId, entries);
        if (Array.isArray(saved)) {
          changeRecommenders((prev) => [
            ...prev.filter((row) => !(row.parentKind === parentKind && row.parentId === parentId)),
            ...saved,
          ]);
        }
      } catch (e) {
        console.error("saveRecommenders failed, refetching", e);
        toast.error('Failed to save "Recommended by".');
        await refetch();
      }
    },
    [contactsRef, recommendersRef, activeProfile?.id, changeRecommenders, refetch, toast],
  );

  const relinkRecommenders = useCallback(
    async (ids: string[], contactId: string | null) => {
      const friend = contactId ? contactsRef.current.find((c) => c.id === contactId) : undefined;
      if (contactId && !friend) return;
      const moved = new Map<string, RecommenderRow>();
      for (const row of recommendersRef.current) {
        if (!ids.includes(row.id)) continue;
        const name = friend?.name ?? row.name;
        const newContactId = friend?.id ?? null;
        const id = recommenderId(row.parentKind, row.parentId, newContactId, name);
        moved.set(row.id, { ...row, id, contactId: newContactId, name, createdAt: Date.now() });
      }
      changeRecommenders((prev) => {
        const ids = new Set([...moved.values()].map((row) => row.id));
        return [...prev.filter((row) => !moved.has(row.id) && !ids.has(row.id)), ...moved.values()];
      });
      try {
        await api.relinkRecommenders(ids, contactId);
      } catch (e) {
        console.error("relinkRecommenders failed, refetching", e);
        toast.error(
          friend ? `Failed to link the names to ${friend.name}.` : "Failed to unlink the names.",
        );
        await refetch();
      }
    },
    [contactsRef, recommendersRef, changeRecommenders, refetch, toast],
  );

  // --- Contact mutators ---

  const addContact = useCallback(
    async (input: ContactInput): Promise<Contact | null> => {
      const optimistic: Contact = {
        friendProfileId: null,
        ...input,
        id: input.id || createLocalEntityId("contact"),
        updatedAt: Date.now(),
      };
      changeContacts((prev) => [...prev, optimistic]);
      try {
        const created = await api.addContact({ ...input, id: optimistic.id });
        if ((created as { offline?: boolean }).offline) return optimistic;
        await refetch();
        return created;
      } catch (e) {
        console.error("addContact failed", e);
        changeContacts((prev) => prev.filter((c) => c.id !== optimistic.id));
        return null;
      }
    },
    [refetch, changeContacts],
  );

  const updateContact = useCallback(
    async (id: string, updates: { name: string }) => {
      const before = contactsRef.current.find((c) => c.id === id);
      changeContacts((prev) => prev.map((c) => (c.id === id ? { ...c, ...updates } : c)));
      try {
        await api.updateContact(id, updates);
      } catch (e) {
        console.error("updateContact failed, refetching", e);
        if (before) changeContacts((prev) => putBackRow(prev, before));
        await refetch();
        throw e;
      }
    },
    [refetch, changeContacts, contactsRef],
  );

  const deleteContact = useCallback(
    async (id: string) => {
      const at = contactsRef.current.findIndex((c) => c.id === id);
      const friend = contactsRef.current[at];
      const linked = recommendersRef.current.filter((row) => row.contactId === id);
      changeContacts((prev) => prev.filter((c) => c.id !== id));
      // The server clears the friend's links and keeps the name.
      changeRecommenders((prev) =>
        prev.map((row) =>
          row.contactId === id ? { ...row, contactId: null, name: friend?.name ?? row.name } : row,
        ),
      );
      try {
        await api.deleteContact(id);
      } catch (e) {
        console.error("deleteContact failed, refetching", e);
        if (friend) changeContacts((prev) => putBack(prev, friend, at));
        changeRecommenders((prev) => linked.reduce(putBackRow, prev));
        await refetch();
        throw e;
      }
    },
    [refetch, changeContacts, changeRecommenders, contactsRef, recommendersRef],
  );

  // --- Pending-inbox mutators ---

  const acceptPendingRecommendation = useCallback(
    async (id: string): Promise<{ importedCount: number; skippedCount: number }> => {
      try {
        const result = await api.acceptPendingRecommendation(id);
        setPendingRecommendations((prev) => prev.filter((p) => p.id !== id));
        // Accept may have created new recs and/or shows. Reconcile both
        // contexts to keep the views in sync.
        await Promise.all([refetch(), refetchLibrary()]);
        return { importedCount: result.importedCount, skippedCount: result.skippedCount ?? 0 };
      } catch (e) {
        console.error("acceptPendingRecommendation failed", e);
        // It may have been accepted or declined elsewhere.
        await refetch();
        throw e;
      }
    },
    [refetch, refetchLibrary],
  );

  const declinePendingRecommendation = useCallback(
    async (id: string) => {
      const at = pendingRef.current.findIndex((p) => p.id === id);
      const removed = pendingRef.current[at];
      setPendingRecommendations((prev) => prev.filter((p) => p.id !== id));
      try {
        await api.declinePendingRecommendation(id);
      } catch (e) {
        console.error("declinePendingRecommendation failed, refetching", e);
        if (removed) setPendingRecommendations((prev) => putBack(prev, removed, at));
        await refetch();
        throw e;
      }
    },
    [refetch, setPendingRecommendations],
  );

  const value = useMemo<RecsContextType>(
    () => ({
      recs,
      contacts,
      recommenders,
      pendingRecommendations,
      pendingDotCount,
      loading,
      error,
      refetch,
      addRecommendation,
      updateRecommendation,
      deleteRecommendation,
      fillRecommendationDetails,
      acceptRecommendation,
      recommendersFor,
      saveRecommenders,
      relinkRecommenders,
      addContact,
      updateContact,
      deleteContact,
      acceptPendingRecommendation,
      declinePendingRecommendation,
      markPendingSeen,
    }),
    [
      recommenders,
      recommendersFor,
      saveRecommenders,
      relinkRecommenders,
      recs,
      contacts,
      pendingRecommendations,
      pendingDotCount,
      loading,
      error,
      refetch,
      addRecommendation,
      updateRecommendation,
      deleteRecommendation,
      fillRecommendationDetails,
      acceptRecommendation,
      addContact,
      updateContact,
      deleteContact,
      acceptPendingRecommendation,
      declinePendingRecommendation,
      markPendingSeen,
    ],
  );

  return <RecsContext.Provider value={value}>{children}</RecsContext.Provider>;
}

export function useRecs(): RecsContextType {
  const ctx = useContext(RecsContext);
  if (!ctx) throw new Error("useRecs must be used within RecsProvider");
  return ctx;
}
