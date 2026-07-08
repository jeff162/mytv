/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Shared recs / contacts / inbox state — the social-graph half of
// the app, parallel to LibraryContext which owns shows + sources.
//
// Background: before this context existed, RecList held all of recs,
// contacts, and the pending-recommendations inbox in its own local
// state and refetched on every tab visit. Because tabs unmount on
// switch, switching to Recs always showed a "Loading recommendations..."
// flash even when the data was unchanged from two seconds ago.
// ContactSheet and ShareModal independently fetched contacts too,
// so the contacts list was the same data fanned out across three
// independent caches.
//
// RecsContext owns the canonical copy of all three lists for the
// active profile. Consumers read via `useRecs()` and call the
// exposed mutators, which apply optimistic updates and reconcile
// with a refetch on failure (mirroring LibraryContext's pattern).
// Accepting a recommendation or pending share triggers `refetchLibrary`
// because those operations also create rows on the library side.
//
// The `mytv-force-refresh-data` subscription handles offline-queue
// flushes the same way LibraryContext does — both contexts re-fetch
// on the event so the offline-queued mutations on either domain
// surface cleanly when the queue drains.

import React, { createContext, useCallback, useContext, useEffect, useMemo, useState } from 'react';
import { useAuth } from './AuthContext';
import { useLibrary } from './LibraryContext';
import { api } from './api';
import {
  acceptLocalRecommendation,
  addLocalContact,
  addLocalRecommendation,
  deleteLocalContact,
  deleteLocalRecommendation,
  ensureLocalSocialSeeded,
  getLocalSocialSnapshot,
  syncLocalLibrary,
  updateLocalContact,
} from './localLibrarySync';
import type { Contact, ContactInput, Recommendation, RecommendationInput } from './types';

// Pending-inbox row from /api/share/inbox. The route joins
// pending_recommendations with the sender's profile name and
// enriches each row with the referenced shows, so the on-the-wire
// shape is wider than a single table row. We keep it loosely typed
// because the only fields the UI reads are id, sentAt, senderName,
// shows[], and recommendationIds.
export interface PendingRecommendation {
  id: string;
  sentAt: string;
  senderProfileId: string;
  senderName: string;
  recommendationIds: string;
  status: string;
  shows: Array<{ id: string; title: string; posterUrl: string | null; service: string | null }>;
}

interface RecsContextType {
  recs: Recommendation[];
  contacts: Contact[];
  pendingRecommendations: PendingRecommendation[];
  // Dot count for the nav indicator: pending recs that arrived since
  // the user last viewed the inbox.
  pendingDotCount: number;
  loading: boolean;
  error: Error | null;

  refetch: () => Promise<void>;

  // --- Recommendation mutators ---
  addRecommendation: (input: RecommendationInput) => Promise<Recommendation | null>;
  deleteRecommendation: (id: string) => Promise<void>;
  // Promotes a recommendation to a show. Triggers a library refetch so
  // the new row surfaces in ShowList / WatchNow. Returns the new
  // show id, or null on failure.
  acceptRecommendation: (id: string) => Promise<string | null>;

  // --- Contact mutators ---
  addContact: (input: ContactInput) => Promise<Contact | null>;
  updateContact: (id: string, updates: { name: string }) => Promise<void>;
  deleteContact: (id: string) => Promise<void>;

  // --- Pending-inbox mutators ---
  // Returns the imported count on success, null on failure.
  acceptPendingRecommendation: (id: string) => Promise<number | null>;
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

function readThreshold(profileId: string | undefined): string {
  const key = thresholdKey(profileId);
  if (!key) return '';
  return localStorage.getItem(key) || '';
}

function writeThreshold(profileId: string | undefined, value: string): void {
  const key = thresholdKey(profileId);
  if (!key) return;
  localStorage.setItem(key, value);
}

// Both sides of the "is this rec new since the last visit?" comparison
// look like timestamps, but they're in *different* string formats:
//   - localStorage threshold: `new Date().toISOString()` → `YYYY-MM-DDTHH:MM:SS.sssZ`
//   - pending_recommendations.sentAt (from SQLite CURRENT_TIMESTAMP):
//     `YYYY-MM-DD HH:MM:SS` (space, no fractional seconds, no Z)
// A lexical compare between them is wrong because the space (0x20)
// sorts below the `T` (0x54), so every SQLite timestamp gets treated
// as older than every client ISO threshold — even when chronologically
// later — and the nav dot never lights up after the first visit. Parse
// to milliseconds before comparing.
function toMillis(s: string | null | undefined): number {
  if (!s) return 0;
  const iso = s.includes('T') ? s : `${s.replace(' ', 'T')}Z`;
  const ms = Date.parse(iso);
  return Number.isFinite(ms) ? ms : 0;
}

export function RecsProvider({ children }: { children: React.ReactNode }) {
  const { activeProfile } = useAuth();
  const { refetch: refetchLibrary } = useLibrary();
  const [recs, setRecs] = useState<Recommendation[]>([]);
  const [contacts, setContacts] = useState<Contact[]>([]);
  const [pendingRecommendations, setPendingRecommendations] = useState<PendingRecommendation[]>([]);
  // Mirror the localStorage threshold in React state so the derived
  // dot count re-renders when the threshold changes (e.g., after
  // markPendingSeen()).
  const [pendingSeenThreshold, setPendingSeenThreshold] = useState<string>(() => readThreshold(activeProfile?.id));
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<Error | null>(null);

  const shouldUseLocalLibrary = useMemo(() => {
    return localStorage.getItem('mytv_local_first_library') === '1';
  }, []);

  const pendingDotCount = useMemo(() => {
    const thresholdMs = toMillis(pendingSeenThreshold);
    return pendingRecommendations.filter((p) => toMillis(p.sentAt) > thresholdMs).length;
  }, [pendingRecommendations, pendingSeenThreshold]);

  const refetch = useCallback(async () => {
    if (!activeProfile) {
      setRecs([]);
      setContacts([]);
      setPendingRecommendations([]);
      setLoading(false);
      return;
    }
    try {
      setError(null);

      if (shouldUseLocalLibrary) {
        await ensureLocalSocialSeeded(activeProfile.id, async () => {
          const [recommendations, contacts] = await Promise.all([
            api.getRecommendations(),
            api.getContacts(),
          ]);
          return {
            recommendations: Array.isArray(recommendations) ? recommendations : [],
            contacts: Array.isArray(contacts) ? contacts : [],
          };
        });

        await syncLocalLibrary(activeProfile.id);
        const snapshot = getLocalSocialSnapshot(activeProfile.id);
        setRecs(Array.isArray(snapshot.recommendations) ? snapshot.recommendations : []);
        setContacts(Array.isArray(snapshot.contacts) ? snapshot.contacts : []);

        try {
          const pendingData = await api.getPendingRecommendations();
          setPendingRecommendations(Array.isArray(pendingData) ? pendingData : []);
        } catch {
          setPendingRecommendations([]);
        }
        return;
      }

      const [recsData, contactsData, pendingData] = await Promise.all([
        api.getRecommendations(),
        api.getContacts(),
        api.getPendingRecommendations(),
      ]);
      setRecs(Array.isArray(recsData) ? recsData : []);
      setContacts(Array.isArray(contactsData) ? contactsData : []);
      setPendingRecommendations(Array.isArray(pendingData) ? pendingData : []);
    } catch (e) {
      console.error('Recs fetch failed', e);
      setError(e instanceof Error ? e : new Error(String(e)));
    } finally {
      setLoading(false);
    }
  }, [activeProfile, shouldUseLocalLibrary]);

  // Refetch when the active profile changes; also rehydrate the
  // per-profile last-seen threshold from localStorage.
  useEffect(() => {
    setLoading(true);
    setPendingSeenThreshold(readThreshold(activeProfile?.id));
    refetch();
  }, [refetch, activeProfile?.id]);

  // Offline-queue flush — same event LibraryContext subscribes to,
  // since recs / contacts mutations can also be offline-queued.
  useEffect(() => {
    const handler = () => { refetch(); };
    window.addEventListener('mytv-force-refresh-data', handler);
    return () => window.removeEventListener('mytv-force-refresh-data', handler);
  }, [refetch]);

  const markPendingSeen = useCallback(() => {
    const now = new Date().toISOString();
    writeThreshold(activeProfile?.id, now);
    setPendingSeenThreshold(now);
  }, [activeProfile?.id]);

  // --- Recommendation mutators ---

  const addRecommendation = useCallback(async (input: RecommendationInput): Promise<Recommendation | null> => {
    try {
      if (shouldUseLocalLibrary && activeProfile) {
        const created = addLocalRecommendation(activeProfile.id, input);
        await syncLocalLibrary(activeProfile.id);
        const snapshot = getLocalSocialSnapshot(activeProfile.id);
        setRecs(Array.isArray(snapshot.recommendations) ? snapshot.recommendations : []);
        return created;
      }
      const created = await api.addRecommendation(input);
      await refetch();
      return created;
    } catch (e) {
      console.error('addRecommendation failed', e);
      return null;
    }
  }, [activeProfile, refetch, shouldUseLocalLibrary]);

  const deleteRecommendation = useCallback(async (id: string) => {
    const previous = recs;
    setRecs((prev) => prev.filter((r) => r.id !== id));
    try {
      if (shouldUseLocalLibrary && activeProfile) {
        deleteLocalRecommendation(activeProfile.id, id);
        await syncLocalLibrary(activeProfile.id);
        return;
      }
      await api.deleteRecommendation(id);
    } catch (e) {
      console.error('deleteRecommendation failed, refetching', e);
      setRecs(previous);
      await refetch();
    }
  }, [activeProfile, recs, refetch, shouldUseLocalLibrary]);

  const acceptRecommendation = useCallback(async (id: string): Promise<string | null> => {
    try {
      if (shouldUseLocalLibrary && activeProfile) {
        const showId = acceptLocalRecommendation(activeProfile.id, id);
        if (!showId) return null;
        const snapshot = getLocalSocialSnapshot(activeProfile.id);
        setRecs(Array.isArray(snapshot.recommendations) ? snapshot.recommendations : []);
        await syncLocalLibrary(activeProfile.id);
        await refetchLibrary();
        return showId;
      }
      const result = await api.acceptRecommendation(id);
      // Optimistic remove — server has already promoted it to a show.
      setRecs((prev) => prev.filter((r) => r.id !== id));
      await refetchLibrary();
      return result.showId;
    } catch (e) {
      console.error('acceptRecommendation failed', e);
      await refetch();
      return null;
    }
  }, [activeProfile, refetch, refetchLibrary, shouldUseLocalLibrary]);

  // --- Contact mutators ---

  const addContact = useCallback(async (input: ContactInput): Promise<Contact | null> => {
    try {
      if (shouldUseLocalLibrary && activeProfile) {
        const created = addLocalContact(activeProfile.id, input);
        await syncLocalLibrary(activeProfile.id);
        const snapshot = getLocalSocialSnapshot(activeProfile.id);
        setContacts(Array.isArray(snapshot.contacts) ? snapshot.contacts : []);
        return created;
      }
      const created = await api.addContact(input);
      await refetch();
      return created;
    } catch (e) {
      console.error('addContact failed', e);
      return null;
    }
  }, [activeProfile, refetch, shouldUseLocalLibrary]);

  const updateContact = useCallback(async (id: string, updates: { name: string }) => {
    const previous = contacts;
    setContacts((prev) => prev.map((c) => (c.id === id ? { ...c, ...updates } : c)));
    try {
      if (shouldUseLocalLibrary && activeProfile) {
        updateLocalContact(activeProfile.id, id, updates);
        await syncLocalLibrary(activeProfile.id);
        return;
      }
      await api.updateContact(id, updates);
    } catch (e) {
      console.error('updateContact failed, refetching', e);
      setContacts(previous);
      await refetch();
    }
  }, [activeProfile, contacts, refetch, shouldUseLocalLibrary]);

  const deleteContact = useCallback(async (id: string) => {
    const previous = contacts;
    setContacts((prev) => prev.filter((c) => c.id !== id));
    try {
      if (shouldUseLocalLibrary && activeProfile) {
        deleteLocalContact(activeProfile.id, id);
        await syncLocalLibrary(activeProfile.id);
        return;
      }
      await api.deleteContact(id);
    } catch (e) {
      console.error('deleteContact failed, refetching', e);
      setContacts(previous);
      await refetch();
    }
  }, [activeProfile, contacts, refetch, shouldUseLocalLibrary]);

  // --- Pending-inbox mutators ---

  const acceptPendingRecommendation = useCallback(async (id: string): Promise<number | null> => {
    try {
      const result = await api.acceptPendingRecommendation(id);
      setPendingRecommendations((prev) => prev.filter((p) => p.id !== id));
      // Accept may have created new recs and/or shows. Reconcile both
      // contexts to keep the views in sync.
      await Promise.all([refetch(), refetchLibrary()]);
      return result.importedCount;
    } catch (e) {
      console.error('acceptPendingRecommendation failed', e);
      return null;
    }
  }, [refetch, refetchLibrary]);

  const declinePendingRecommendation = useCallback(async (id: string) => {
    const previous = pendingRecommendations;
    setPendingRecommendations((prev) => prev.filter((p) => p.id !== id));
    try {
      await api.declinePendingRecommendation(id);
    } catch (e) {
      console.error('declinePendingRecommendation failed, refetching', e);
      setPendingRecommendations(previous);
      await refetch();
    }
  }, [pendingRecommendations, refetch]);

  const value = useMemo<RecsContextType>(() => ({
    recs,
    contacts,
    pendingRecommendations,
    pendingDotCount,
    loading,
    error,
    refetch,
    addRecommendation,
    deleteRecommendation,
    acceptRecommendation,
    addContact,
    updateContact,
    deleteContact,
    acceptPendingRecommendation,
    declinePendingRecommendation,
    markPendingSeen,
  }), [
    recs, contacts, pendingRecommendations, pendingDotCount,
    loading, error,
    refetch,
    addRecommendation, deleteRecommendation, acceptRecommendation,
    addContact, updateContact, deleteContact,
    acceptPendingRecommendation, declinePendingRecommendation, markPendingSeen,
  ]);

  return <RecsContext.Provider value={value}>{children}</RecsContext.Provider>;
}

export function useRecs(): RecsContextType {
  const ctx = useContext(RecsContext);
  if (!ctx) throw new Error('useRecs must be used within RecsProvider');
  return ctx;
}
