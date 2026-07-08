/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */
import { firebaseConfig } from './firebaseConfig';
import {
  clearOfflineQueue,
  createLocalEntityId,
  getDefaultDeviceName,
  getDeviceId,
  queueOfflineRequest,
  readOfflineQueue,
  writeOfflineQueue,
  type OfflineRequestOptions,
  type SyncOperation,
} from './syncOperations';
import type {
  AccountSettings,
  ApiSuccess,
  AppConfig,
  Contact,
  ContactInput,
  DeleteSourceResponse,
  ExportPayload,
  ImportDataResponse,
  NetworkPreference,
  Profile,
  ProfileInput,
  ProfileUpdate,
  Recommendation,
  RecommendationInput,
  SearchResult,
  ShareBundleResponse,
  ShareImportResponse,
  Show,
  ShowInput,
  ShowUpdate,
  Source,
  SourceInput,
  SourceUpdate,
  TmdbSearchSuggestion,
  TmdbSeasonDetails,
  TmdbShowDetails,
} from './types';

// --- API Client Strategy ---
// Default deployments don't require authentication and use a
// synthetic `local` accountId. When the server reports
// `authorizationRequired: true`, this function reads the Firebase
// Auth state and uses the Firebase uid as the `x-account-id`.

let isServerReachable = true;
let pingInterval: any = null;
const MUTATING_METHODS = ['POST', 'PATCH', 'PUT', 'DELETE'];

async function checkServerPing() {
  if (!navigator.onLine) return;
  try {
    const pingController = new AbortController();
    const pingTimeout = setTimeout(() => pingController.abort(), 2000);
    // Use HEAD to bypass the ServiceWorker GET cache route configuration
    const res = await fetch('/api/config?t=' + Date.now(), { method: 'HEAD', signal: pingController.signal, cache: 'no-store' });
    clearTimeout(pingTimeout);
    if (res.ok) {
      console.log("Server is reachable again!");
      setServerReachable(true);
      api.processSyncQueue();
    }
  } catch(e) {}
}

window.addEventListener('online', () => {
  if (!isServerReachable) {
    checkServerPing();
  }
});

function setServerReachable(reachable: boolean) {
  if (isServerReachable === reachable) return;
  isServerReachable = reachable;
  window.dispatchEvent(new CustomEvent('server-reachable-status', { detail: { reachable } }));
  
  if (!reachable) {
    if (!pingInterval) {
      pingInterval = setInterval(checkServerPing, 5000);
    }
  } else {
    if (pingInterval) {
      clearInterval(pingInterval);
      pingInterval = null;
    }
  }
}

function isMutatingRequest(method: string | undefined): boolean {
  return method ? MUTATING_METHODS.includes(method.toUpperCase()) : false;
}

function serializeOfflineOptions(options: RequestInit, headers: Record<string, string>): OfflineRequestOptions {
  return {
    method: options.method,
    headers,
    body: typeof options.body === 'string' ? options.body : undefined,
  };
}

async function fetchWithAuth(url: string, options: RequestInit = {}) {
  let accountId = '';
  let profileId = '';

  // 1. AuthContext seeds this from /api/config; deployments without
  //    authentication treat every caller as the synthetic 'local' account.
  const authorizationRequired = localStorage.getItem('mytv_authorization_required') === 'true';
  const localId = localStorage.getItem('mytv_profile_id');

  if (!authorizationRequired) {
    accountId = 'local';
    profileId = localId || '';
  } else if (firebaseConfig.apiKey) {
    try {
      const { auth } = await import('./firebase');
      const user = auth.currentUser;
      if (user) {
        accountId = user.uid;
      }
      profileId = localId || '';
    } catch (e) {
      console.warn("Firebase not ready for API call", e);
    }
  } 

  if (!accountId && localId) {
    accountId = 'local';
    profileId = localId;
  }

  const headers: any = {
    ...options.headers,
    'Content-Type': 'application/json',
  };

  if (accountId) headers['x-account-id'] = accountId;
  if (profileId) headers['x-profile-id'] = profileId;

  if (!navigator.onLine || !isServerReachable) {
    if (isMutatingRequest(options.method)) {
      console.log("Queueing offline request:", url);
      const item = queueOfflineRequest(url, serializeOfflineOptions(options, headers), profileId);
      
      window.dispatchEvent(new CustomEvent('offline-action-queued'));
      return { success: true, offline: true, id: item.operation.operationId };
    }
    if (!options.method || options.method === 'GET') {
      const cached = localStorage.getItem(`mytv_fallback_${url.split('?')[0]}`);
      if (cached) {
        try { return JSON.parse(cached); } catch { return []; }
      }
      return [];
    }
  }

  let response;
  const controller = new AbortController();
  const timeoutId = setTimeout(() => controller.abort(), 5000); // 5s timeout

  try {
    response = await fetch(url, { ...options, headers, signal: controller.signal });
    clearTimeout(timeoutId);
    
    // If we succeeded, ensure reachable is true
    if (!isServerReachable) {
      setServerReachable(true);
    }
  } catch (e: any) {
    clearTimeout(timeoutId);
    if (!navigator.onLine || e instanceof TypeError || e.name === 'AbortError') {
      console.log("Fetch failed, entering unreachable state");
      setServerReachable(false);

      if (isMutatingRequest(options.method)) {
        console.log("Queueing offline request:", url);
        const item = queueOfflineRequest(url, serializeOfflineOptions(options, headers), profileId);
        
        window.dispatchEvent(new CustomEvent('offline-action-queued'));
        return { success: true, offline: true, id: item.operation.operationId };
      }
      if (!options.method || options.method === 'GET') {
        const cached = localStorage.getItem(`mytv_fallback_${url.split('?')[0]}`);
        if (cached) {
          try { return JSON.parse(cached); } catch { return []; }
        }
        return [];
      }
    }
    throw e;
  }

  const text = await response.text();
  
  // Workbox might return a 504 on offline GET requests if nothing is in
  // the cache. If we have a cached response, surface it; otherwise the
  // request genuinely failed and we throw so callers can distinguish
  // that from "no data" (the older `return []` shadow-merged the two).
  if (!response.ok) {
    if (response.status === 504) {
      if (!options.method || options.method === 'GET') {
        const cached = localStorage.getItem(`mytv_fallback_${url.split('?')[0]}`);
        if (cached) {
          try { return JSON.parse(cached); } catch (e) {
            console.error(`Failed to parse cached fallback for ${url}`, e);
            throw new Error('Cached response is corrupted');
          }
        }
        throw new Error('Offline and no cached response available');
      }
    }
    try {
      const error = JSON.parse(text);
      const err = new Error(error.error || "Request failed") as any;
      Object.assign(err, error);
      throw err;
    } catch (e: any) {
      if (e.unrecognizedProfileId || e.senderName) throw e;
      console.error(`API Error (${response.status}) at ${url}:`, text.slice(0, 500));
      throw new Error(`Server returned ${response.status}: ${text.slice(0, 50) || 'Check console'}`);
    }
  }

  try {
    const data = JSON.parse(text);
    if (!options.method || options.method === 'GET') {
      localStorage.setItem(`mytv_fallback_${url.split('?')[0]}`, JSON.stringify(data));
    }
    return data;
  } catch (e) {
    // The two failure modes here used to silently `return []` for GETs:
    //   1) the server is mid-restart and is serving the placeholder
    //      `<title>Starting Server...</title>` HTML — transient.
    //   2) we got back something that isn't JSON at all — a real bug
    //      somewhere upstream.
    // Both got conflated with "no data," and a caller renderered an
    // empty list when it should have surfaced an error or retried.
    // We throw on both now; consumers that want the empty-list UX can
    // catch and produce it themselves.
    if (text.includes('<title>Starting Server...</title>')) {
      throw new Error("Server is starting or restarting, please wait a moment and try again.");
    }
    console.error(`Failed to parse JSON from ${url}:`, text.slice(0, 500));
    throw new Error("Invalid server response format");
  }
}

// Re-entrancy guard for `processSyncQueue`. Multiple paths can
// trigger a flush concurrently — `OfflineIndicator`'s mount effect,
// its `subscribeToOnline` callback, and the module-level `online`
// listener that fires through `checkServerPing`. Without this flag,
// two concurrent invocations could both read the same queue before
// either clears it (the LocalStorage read+clear isn't atomic),
// causing every queued item to replay twice. The flag is set
// immediately on entry and cleared in `finally`.
let isProcessingQueue = false;

export const api = {
  async processSyncQueue() {
    if (isProcessingQueue) return;
    isProcessingQueue = true;
    try {
      const queueJson = localStorage.getItem('mytv_sync_queue');
      if (!queueJson) return;
      const queue = readOfflineQueue();
      if (queue.length === 0) return;
      console.log(`Processing ${queue.length} queued offline actions...`);
      clearOfflineQueue();
      
      let allSuccess = true;
      for (const item of queue) {
        try {
          const controller = new AbortController();
          const timeoutId = setTimeout(() => controller.abort(), 6000);
          await fetch(item.url, { ...item.options, signal: controller.signal });
          clearTimeout(timeoutId);
        } catch (e: any) {
          console.error("Failed to sync queued item:", item, e);
          const currentQueue = readOfflineQueue();
          currentQueue.push(item);
          writeOfflineQueue(currentQueue);
          setServerReachable(false); // Make sure it goes back to false!
          // We must break to avoid re-queueing everything else out of order with waiting
          const remaining = queue.slice(queue.indexOf(item) + 1);
          if (remaining.length > 0) {
            const upQueue = readOfflineQueue();
            writeOfflineQueue([...upQueue, ...remaining]);
          }
          allSuccess = false;
          break;
        }
      }
      
      if (allSuccess) {
        console.log("Offline queue synced successfully.");
        window.dispatchEvent(new CustomEvent('offline-sync-complete'));
      }
    } catch (e) {
      console.error("Error processing sync queue", e);
    } finally {
      isProcessingQueue = false;
    }
  },
  async getShows(): Promise<Show[]> {
    return fetchWithAuth(`/api/shows?t=${Date.now()}`);
  },
  async addShow(show: ShowInput): Promise<Show> {
    const input = { ...show, id: show.id || createLocalEntityId('show') };
    return fetchWithAuth('/api/shows', {
      method: 'POST',
      body: JSON.stringify(input),
    });
  },
  async updateShow(id: string, updates: ShowUpdate): Promise<ApiSuccess> {
    return fetchWithAuth(`/api/shows/${id}`, {
      method: 'PATCH',
      body: JSON.stringify(updates),
    });
  },
  async deleteShow(id: string): Promise<ApiSuccess> {
    return fetchWithAuth(`/api/shows/${id}`, {
      method: 'DELETE',
    });
  },
  async getRecommendations(): Promise<Recommendation[]> {
    return fetchWithAuth(`/api/recommendations?t=${Date.now()}`);
  },
  async addRecommendation(rec: RecommendationInput): Promise<Recommendation> {
    const input = { ...rec, id: rec.id || createLocalEntityId('recommendation') };
    return fetchWithAuth('/api/recommendations', {
      method: 'POST',
      body: JSON.stringify(input),
    });
  },
  async deleteRecommendation(id: string): Promise<ApiSuccess> {
    return fetchWithAuth(`/api/recommendations/${id}`, {
      method: 'DELETE',
    });
  },
  async acceptRecommendation(id: string): Promise<{ success: true; showId: string }> {
    return fetchWithAuth(`/api/recommendations/${id}/accept`, {
      method: 'POST',
    });
  },
  async searchShow(title: string): Promise<SearchResult> {
    return fetchWithAuth('/api/search', {
      method: 'POST',
      body: JSON.stringify({ title }),
    });
  },
  async searchSuggestions(query: string): Promise<{ results: TmdbSearchSuggestion[] }> {
    return fetchWithAuth(`/api/tmdb/search?q=${encodeURIComponent(query)}`);
  },
  async refreshShows(): Promise<{ success: true; updatedCount: number }> {
    return fetchWithAuth('/api/shows/refresh', { method: 'POST' });
  },
  async getSeasonDetails(tmdbId: number | string, seasonNumber: number | string): Promise<TmdbSeasonDetails> {
    return fetchWithAuth(`/api/tmdb/show/${tmdbId}/season/${seasonNumber}`);
  },
  async getShowDetails(tmdbId: number | string): Promise<TmdbShowDetails> {
    return fetchWithAuth(`/api/tmdb/show/${tmdbId}`);
  },

  async getSources(): Promise<Source[]> {
    return fetchWithAuth(`/api/sources?t=${Date.now()}`);
  },
  async addSource(source: SourceInput): Promise<Source> {
    const input = { ...source, id: source.id || createLocalEntityId('source') };
    return fetchWithAuth('/api/sources', {
      method: 'POST',
      body: JSON.stringify(input)
    });
  },
  async updateSource(id: string, updates: SourceUpdate): Promise<ApiSuccess | { status: string }> {
    return fetchWithAuth(`/api/sources/${id}`, {
      method: 'PATCH',
      body: JSON.stringify(updates)
    });
  },
  async deleteSource(id: string): Promise<DeleteSourceResponse> {
    return fetchWithAuth(`/api/sources/${id}`, {
      method: 'DELETE'
    });
  },

  async getNetworkPreferences(): Promise<NetworkPreference[]> {
    return fetchWithAuth(`/api/network-preferences?t=${Date.now()}`);
  },
  async saveNetworkPreference(networkName: string, serviceName: string): Promise<ApiSuccess> {
    return fetchWithAuth('/api/network-preferences', {
      method: 'POST',
      body: JSON.stringify({ networkName, serviceName })
    });
  },

  async sendLocalRecommendations(showIds: string[], recipientProfileIds: string[]): Promise<{ success: true; sentTo: number }> {
    return fetchWithAuth('/api/share/send-local', {
      method: 'POST',
      body: JSON.stringify({ showIds, recipientProfileIds })
    });
  },

  async getPendingRecommendations(): Promise<any[]> {
    return fetchWithAuth(`/api/share/inbox?t=${Date.now()}`);
  },

  async getSentRecommendations(): Promise<any[]> {
    return fetchWithAuth(`/api/share/sent?t=${Date.now()}`);
  },

  async acceptPendingRecommendation(id: string): Promise<{ success: true; importedCount: number }> {
    return fetchWithAuth(`/api/share/inbox/${id}/accept`, { method: 'POST' });
  },

  async declinePendingRecommendation(id: string): Promise<{ success: true }> {
    return fetchWithAuth(`/api/share/inbox/${id}/decline`, { method: 'POST' });
  },
  async getContacts(): Promise<Contact[]> {
    return fetchWithAuth(`/api/contacts?t=${Date.now()}`);
  },
  async getContactSuggestions(): Promise<string[]> {
    return fetchWithAuth(`/api/contacts/suggestions?t=${Date.now()}`);
  },
  async addContact(contact: ContactInput): Promise<Contact> {
    const input = { ...contact, id: contact.id || createLocalEntityId('contact') };
    return fetchWithAuth('/api/contacts', {
      method: 'POST',
      body: JSON.stringify(input)
    });
  },
  async updateContact(id: string, updates: { name: string }): Promise<ApiSuccess> {
    return fetchWithAuth(`/api/contacts/${id}`, {
      method: 'PATCH',
      body: JSON.stringify(updates)
    });
  },
  async deleteContact(id: string): Promise<ApiSuccess> {
    return fetchWithAuth(`/api/contacts/${id}`, {
      method: 'DELETE'
    });
  },
  async generateShareBundle(showIds: string[], mySecret: string, senderName: string, contactIds?: string[]): Promise<ShareBundleResponse> {
    return fetchWithAuth('/api/share/bundle', {
      method: 'POST',
      body: JSON.stringify({ showIds, mySecret, senderName, contactIds })
    });
  },
  async importShareBundle(
    payload: string | object,
    mySecret?: string,
    dryRun?: boolean,
  ): Promise<ShareImportResponse> {
    return fetchWithAuth('/api/share/import', {
      method: 'POST',
      body: JSON.stringify({ payload, mySecret, dryRun })
    });
  },

  async exportData(type: 'all' | 'shows' | 'full' = 'all'): Promise<ExportPayload> {
    return fetchWithAuth(`/api/export?type=${type}`);
  },

  async exportRecommendations(mySecret: string): Promise<ShareBundleResponse> {
    return fetchWithAuth('/api/export/recommendations', {
      method: 'POST',
      body: JSON.stringify({ mySecret })
    });
  },

  async importData(data: ExportPayload): Promise<ImportDataResponse> {
    return fetchWithAuth('/api/import', {
      method: 'POST',
      body: JSON.stringify(data)
    });
  },

  async clearData(): Promise<ApiSuccess> {
    return fetchWithAuth('/api/data', {
      method: 'DELETE'
    });
  },

  // --- Profile / config endpoints ---
  // Used by AuthContext. `getConfig` and `getProfiles` benefit from
  // fetchWithAuth's offline cache (`mytv_fallback_*`); profile
  // mutations get queued for replay when offline.
  async getConfig(): Promise<AppConfig> {
    return fetchWithAuth('/api/config');
  },
  async getProfiles(): Promise<Profile[]> {
    return fetchWithAuth('/api/profiles');
  },
  async createProfile(input: ProfileInput): Promise<Profile> {
    const profile = { ...input, id: input.id || createLocalEntityId('profile') };
    return fetchWithAuth('/api/profiles', {
      method: 'POST',
      body: JSON.stringify(profile),
    });
  },
  async updateProfile(id: string, updates: ProfileUpdate): Promise<Profile> {
    return fetchWithAuth(`/api/profiles/${id}`, {
      method: 'PATCH',
      body: JSON.stringify(updates),
    });
  },
  async deleteProfile(id: string): Promise<ApiSuccess> {
    return fetchWithAuth(`/api/profiles/${id}`, {
      method: 'DELETE',
    });
  },

  async getAccountSettings(): Promise<AccountSettings> {
    return fetchWithAuth(`/api/account-settings?t=${Date.now()}`);
  },
  async updateAccountSettings(updates: Partial<AccountSettings>): Promise<ApiSuccess> {
    return fetchWithAuth('/api/account-settings', {
      method: 'PUT',
      body: JSON.stringify(updates),
    });
  },

  async pushSyncOperations(operations: SyncOperation[]): Promise<{
    success: true;
    accepted: number;
    applied: number;
    storedOnly: number;
    skipped: number;
    errors: Array<{ operationId: string | null; error: string }>;
    cursor: number;
  }> {
    return fetchWithAuth('/api/sync/push', {
      method: 'POST',
      body: JSON.stringify({ deviceId: getDeviceId(), deviceName: getDefaultDeviceName(), operations }),
    });
  },

  async registerSyncDevice(name = getDefaultDeviceName()): Promise<{
    success: true;
    device: SyncDevice | null;
  }> {
    return fetchWithAuth('/api/sync/devices', {
      method: 'POST',
      body: JSON.stringify({ deviceId: getDeviceId(), name }),
    });
  },

  async getSyncDevices(): Promise<{ success: true; devices: SyncDevice[] }> {
    return fetchWithAuth('/api/sync/devices');
  },

  async updateSyncCursor(cursor: number): Promise<{
    success: true;
    device: SyncDevice | null;
  }> {
    return fetchWithAuth(`/api/sync/devices/${encodeURIComponent(getDeviceId())}/cursor`, {
      method: 'PATCH',
      body: JSON.stringify({ cursor }),
    });
  },

  async pullSyncOperations(options: { since?: number; excludeDeviceId?: string; limit?: number; useDeviceCursor?: boolean } = {}): Promise<{
    success: true;
    cursor: number;
    latestSequence: number;
    hasMore: boolean;
    operations: Array<SyncOperation & { sequence: number; receivedAt: string }>;
  }> {
    const params = new URLSearchParams();
    params.set('since', String(options.since ?? 0));
    if (options.useDeviceCursor !== false) params.set('deviceId', getDeviceId());
    if (options.excludeDeviceId) params.set('excludeDeviceId', options.excludeDeviceId);
    if (options.limit !== undefined) params.set('limit', String(options.limit));
    return fetchWithAuth(`/api/sync/pull?${params.toString()}`);
  },

  isServerReachable(): boolean {
    return isServerReachable;
  }
};

export type { AppConfig };

export interface SyncDevice {
  deviceId: string;
  accountId: string;
  profileId: string;
  name: string | null;
  lastPulledSequence: number;
  createdAt: string;
  updatedAt: string;
  lastSeenAt: string;
}
