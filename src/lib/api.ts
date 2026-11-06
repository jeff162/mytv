/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */
import {
  clearOfflineQueue,
  createLocalEntityId,
  queueOfflineRequest,
  readOfflineQueue,
  writeOfflineQueue,
  type OfflineRequestOptions,
} from "./syncOperations";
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
  TmdbShowData,
  TmdbShowDetails,
} from "./types";

// --- API Client Strategy ---
// There is no login: every request carries the fixed `local` account
// and the active profile's id (see server/auth.ts).

let isServerReachable = true;
let pingInterval: any = null;
const MUTATING_METHODS = ["POST", "PATCH", "PUT", "DELETE"];
const OFFLINE_NOT_QUEUED = "Can't reach the MyTV server. Check your connection and try again.";

// Thrown instead of queueing a `queueOffline: false` write while the server
// can't be reached, so callers can tell it from a refusal by the server.
export class ServerUnreachableError extends Error {
  constructor() {
    super(OFFLINE_NOT_QUEUED);
    this.name = "ServerUnreachableError";
  }
}

async function checkServerPing() {
  if (!navigator.onLine) return;
  try {
    const pingController = new AbortController();
    const pingTimeout = setTimeout(() => pingController.abort(), 2000);
    // Use HEAD to bypass the ServiceWorker GET cache route configuration
    const res = await fetch("/api/config?t=" + Date.now(), {
      method: "HEAD",
      signal: pingController.signal,
      cache: "no-store",
    });
    clearTimeout(pingTimeout);
    if (res.ok) {
      console.log("Server is reachable again!");
      setServerReachable(true);
      api.processSyncQueue();
    }
  } catch (e) {}
}

window.addEventListener("online", () => {
  if (!isServerReachable) {
    checkServerPing();
  }
});

function setServerReachable(reachable: boolean) {
  if (isServerReachable === reachable) return;
  isServerReachable = reachable;
  window.dispatchEvent(new CustomEvent("server-reachable-status", { detail: { reachable } }));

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

function serializeOfflineOptions(
  options: RequestInit,
  headers: Record<string, string>,
): OfflineRequestOptions {
  return {
    method: options.method,
    headers,
    body: typeof options.body === "string" ? options.body : undefined,
  };
}

// `queueOffline: false` is for writes that only make sense with an answer
// right now, such as making a share code: replaying one later would give
// nobody the code. Those throw when offline instead of being queued.
async function fetchWithAuth(
  url: string,
  options: RequestInit = {},
  { queueOffline = true }: { queueOffline?: boolean } = {},
) {
  const accountId = "local";
  const profileId = localStorage.getItem("mytv_profile_id") || "";

  const headers: any = {
    ...options.headers,
    "Content-Type": "application/json",
  };

  headers["x-account-id"] = accountId;
  if (profileId) headers["x-profile-id"] = profileId;

  if (!navigator.onLine || !isServerReachable) {
    if (isMutatingRequest(options.method)) {
      if (!queueOffline) throw new ServerUnreachableError();
      console.log("Queueing offline request:", url);
      const item = queueOfflineRequest(url, serializeOfflineOptions(options, headers), profileId);

      window.dispatchEvent(new CustomEvent("offline-action-queued"));
      return { success: true, offline: true, id: item.operation.operationId };
    }
    if (!options.method || options.method === "GET") {
      const cached = localStorage.getItem(`mytv_fallback_${url.split("?")[0]}`);
      if (cached) {
        try {
          return JSON.parse(cached);
        } catch {
          return [];
        }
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
    if (!navigator.onLine || e instanceof TypeError || e.name === "AbortError") {
      console.log("Fetch failed, entering unreachable state");
      setServerReachable(false);

      if (isMutatingRequest(options.method)) {
        if (!queueOffline) throw new ServerUnreachableError();
        console.log("Queueing offline request:", url);
        const item = queueOfflineRequest(url, serializeOfflineOptions(options, headers), profileId);

        window.dispatchEvent(new CustomEvent("offline-action-queued"));
        return { success: true, offline: true, id: item.operation.operationId };
      }
      if (!options.method || options.method === "GET") {
        const cached = localStorage.getItem(`mytv_fallback_${url.split("?")[0]}`);
        if (cached) {
          try {
            return JSON.parse(cached);
          } catch {
            return [];
          }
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
      if (!options.method || options.method === "GET") {
        const cached = localStorage.getItem(`mytv_fallback_${url.split("?")[0]}`);
        if (cached) {
          try {
            return JSON.parse(cached);
          } catch (e) {
            console.error(`Failed to parse cached fallback for ${url}`, e);
            throw new Error("Cached response is corrupted");
          }
        }
        throw new Error("Offline and no cached response available");
      }
    }
    try {
      const error = JSON.parse(text);
      const err = new Error(error.error || "Request failed") as any;
      Object.assign(err, error);
      throw err;
    } catch (e: any) {
      // 409 is a conflict the caller resolves, such as a stale show
      // progress edit, so it keeps the server's error fields.
      if (e.unrecognizedProfileId || e.senderName || (response.status === 409 && e.error)) throw e;
      console.error(`API Error (${response.status}) at ${url}:`, text.slice(0, 500));
      throw new Error(
        `Server returned ${response.status}: ${text.slice(0, 50) || "Check console"}`,
      );
    }
  }

  try {
    const data = JSON.parse(text);
    if (!options.method || options.method === "GET") {
      localStorage.setItem(`mytv_fallback_${url.split("?")[0]}`, JSON.stringify(data));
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
    if (text.includes("<title>Starting Server...</title>")) {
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
      const queueJson = localStorage.getItem("mytv_sync_queue");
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
        window.dispatchEvent(new CustomEvent("offline-sync-complete"));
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
    const input = { ...show, id: show.id || createLocalEntityId("show") };
    return fetchWithAuth("/api/shows", {
      method: "POST",
      body: JSON.stringify(input),
    });
  },
  // `baseProgressVersion` is the show's progressVersion as this page last
  // saw it. Send it with progress changes so the server can reject the
  // edit if another device has moved the progress since.
  async updateShow(
    id: string,
    updates: ShowUpdate,
    baseProgressVersion?: number,
  ): Promise<ApiSuccess> {
    const body =
      baseProgressVersion == null
        ? updates
        : { ...updates, baseVersions: { progress: baseProgressVersion } };
    return fetchWithAuth(`/api/shows/${id}`, {
      method: "PATCH",
      body: JSON.stringify(body),
    });
  },
  async deleteShow(id: string): Promise<ApiSuccess> {
    return fetchWithAuth(`/api/shows/${id}`, {
      method: "DELETE",
    });
  },
  async getRecommendations(): Promise<Recommendation[]> {
    return fetchWithAuth(`/api/recommendations?t=${Date.now()}`);
  },
  async addRecommendation(rec: RecommendationInput): Promise<Recommendation> {
    const input = { ...rec, id: rec.id || createLocalEntityId("recommendation") };
    return fetchWithAuth("/api/recommendations", {
      method: "POST",
      body: JSON.stringify(input),
    });
  },
  // Asks the server to fetch and store a recommendation's TMDB details.
  // Not queued offline: the card simply tries again next time.
  async fillRecommendationDetails(id: string): Promise<{ tmdbData: TmdbShowData }> {
    return fetchWithAuth(
      `/api/recommendations/${id}/details`,
      { method: "POST" },
      { queueOffline: false },
    );
  },
  async deleteRecommendation(id: string): Promise<ApiSuccess> {
    return fetchWithAuth(`/api/recommendations/${id}`, {
      method: "DELETE",
    });
  },
  async acceptRecommendation(id: string): Promise<{ success: true; showId: string }> {
    return fetchWithAuth(`/api/recommendations/${id}/accept`, {
      method: "POST",
    });
  },
  async searchShow(title: string): Promise<SearchResult> {
    return fetchWithAuth("/api/search", {
      method: "POST",
      body: JSON.stringify({ title }),
    });
  },
  async searchSuggestions(query: string): Promise<{ results: TmdbSearchSuggestion[] }> {
    return fetchWithAuth(`/api/tmdb/search?q=${encodeURIComponent(query)}`);
  },
  async refreshShows(): Promise<{ success: true; updatedCount: number }> {
    return fetchWithAuth("/api/shows/refresh", { method: "POST" });
  },
  async getSeasonDetails(
    tmdbId: number | string,
    seasonNumber: number | string,
  ): Promise<TmdbSeasonDetails> {
    return fetchWithAuth(`/api/tmdb/show/${tmdbId}/season/${seasonNumber}`);
  },
  async getShowDetails(tmdbId: number | string): Promise<TmdbShowDetails> {
    return fetchWithAuth(`/api/tmdb/show/${tmdbId}`);
  },

  async getSources(): Promise<Source[]> {
    return fetchWithAuth(`/api/sources?t=${Date.now()}`);
  },
  async addSource(source: SourceInput): Promise<Source> {
    const input = { ...source, id: source.id || createLocalEntityId("source") };
    return fetchWithAuth("/api/sources", {
      method: "POST",
      body: JSON.stringify(input),
    });
  },
  async updateSource(id: string, updates: SourceUpdate): Promise<ApiSuccess | { status: string }> {
    return fetchWithAuth(`/api/sources/${id}`, {
      method: "PATCH",
      body: JSON.stringify(updates),
    });
  },
  async deleteSource(id: string): Promise<DeleteSourceResponse> {
    return fetchWithAuth(`/api/sources/${id}`, {
      method: "DELETE",
    });
  },

  async getNetworkPreferences(): Promise<NetworkPreference[]> {
    return fetchWithAuth(`/api/network-preferences?t=${Date.now()}`);
  },
  async saveNetworkPreference(networkName: string, serviceName: string): Promise<ApiSuccess> {
    return fetchWithAuth("/api/network-preferences", {
      method: "POST",
      body: JSON.stringify({ networkName, serviceName }),
    });
  },

  // Refused rather than queued offline: a queued send would report success
  // now and could fail on replay with nobody told.
  async sendLocalRecommendations(
    showIds: string[],
    recipientProfileIds: string[],
  ): Promise<{ success: true; sentTo: number }> {
    return fetchWithAuth(
      "/api/share/send-local",
      {
        method: "POST",
        body: JSON.stringify({ showIds, recipientProfileIds }),
      },
      { queueOffline: false },
    );
  },

  async getPendingRecommendations(): Promise<any[]> {
    return fetchWithAuth(`/api/share/inbox?t=${Date.now()}`);
  },

  async getSentRecommendations(): Promise<any[]> {
    return fetchWithAuth(`/api/share/sent?t=${Date.now()}`);
  },

  // Accept and decline act on a send the server owns, and the answer (what
  // was skipped, or that it was handled elsewhere) matters now, so they are
  // refused rather than queued while the server can't be reached.
  async acceptPendingRecommendation(
    id: string,
  ): Promise<{ success: true; importedCount: number; skippedCount: number }> {
    return fetchWithAuth(
      `/api/share/inbox/${id}/accept`,
      { method: "POST" },
      { queueOffline: false },
    );
  },

  async declinePendingRecommendation(id: string): Promise<{ success: true }> {
    return fetchWithAuth(
      `/api/share/inbox/${id}/decline`,
      { method: "POST" },
      { queueOffline: false },
    );
  },
  async getContacts(): Promise<Contact[]> {
    return fetchWithAuth(`/api/contacts?t=${Date.now()}`);
  },
  async getContactSuggestions(): Promise<string[]> {
    return fetchWithAuth(`/api/contacts/suggestions?t=${Date.now()}`);
  },
  async addContact(contact: ContactInput): Promise<Contact> {
    const input = { ...contact, id: contact.id || createLocalEntityId("contact") };
    return fetchWithAuth("/api/contacts", {
      method: "POST",
      body: JSON.stringify(input),
    });
  },
  async updateContact(id: string, updates: { name: string }): Promise<ApiSuccess> {
    return fetchWithAuth(`/api/contacts/${id}`, {
      method: "PATCH",
      body: JSON.stringify(updates),
    });
  },
  async deleteContact(id: string): Promise<ApiSuccess> {
    return fetchWithAuth(`/api/contacts/${id}`, {
      method: "DELETE",
    });
  },
  async generateShareBundle(
    showIds: string[],
    senderName: string,
    contactIds?: string[],
  ): Promise<ShareBundleResponse> {
    return fetchWithAuth(
      "/api/share/bundle",
      {
        method: "POST",
        body: JSON.stringify({ showIds, senderName, contactIds }),
      },
      { queueOffline: false },
    );
  },
  async importShareBundle(
    payload: string | object,
    dryRun?: boolean,
  ): Promise<ShareImportResponse> {
    return fetchWithAuth("/api/share/import", {
      method: "POST",
      body: JSON.stringify({ payload, dryRun }),
    });
  },

  async exportData(type: "all" | "shows" | "full" = "all"): Promise<ExportPayload> {
    return fetchWithAuth(`/api/export?type=${type}`);
  },

  async exportRecommendations(): Promise<ShareBundleResponse> {
    return fetchWithAuth("/api/export/recommendations", {
      method: "POST",
    });
  },

  // `backup` must be the parsed file untouched: the server checks its
  // integrity hash. Import options travel beside it, never inside it.
  async importData(
    backup: ExportPayload,
    options: { strategy: "replace" | "additive" | "recommendations"; recommenderName: string },
  ): Promise<ImportDataResponse> {
    return fetchWithAuth("/api/import", {
      method: "POST",
      body: JSON.stringify({ backup, ...options }),
    });
  },

  async clearData(): Promise<ApiSuccess> {
    return fetchWithAuth("/api/data", {
      method: "DELETE",
    });
  },

  // --- Profile / config endpoints ---
  // Used by AuthContext. `getConfig` and `getProfiles` benefit from
  // fetchWithAuth's offline cache (`mytv_fallback_*`); profile
  // mutations get queued for replay when offline.
  async getConfig(): Promise<AppConfig> {
    return fetchWithAuth("/api/config");
  },
  async getProfiles(): Promise<Profile[]> {
    return fetchWithAuth("/api/profiles");
  },
  async createProfile(input: ProfileInput): Promise<Profile> {
    const profile = { ...input, id: input.id || createLocalEntityId("profile") };
    return fetchWithAuth("/api/profiles", {
      method: "POST",
      body: JSON.stringify(profile),
    });
  },
  async updateProfile(id: string, updates: ProfileUpdate): Promise<Profile> {
    return fetchWithAuth(`/api/profiles/${id}`, {
      method: "PATCH",
      body: JSON.stringify(updates),
    });
  },
  // The active profile's share secret; the server refuses any other.
  async getShareSecret(profileId: string): Promise<{ shareSecret: string }> {
    return fetchWithAuth(`/api/profiles/${profileId}/share-secret`);
  },
  async deleteProfile(id: string): Promise<ApiSuccess> {
    return fetchWithAuth(`/api/profiles/${id}`, {
      method: "DELETE",
    });
  },

  async getAccountSettings(): Promise<AccountSettings> {
    return fetchWithAuth(`/api/account-settings?t=${Date.now()}`);
  },
  async updateAccountSettings(updates: Partial<AccountSettings>): Promise<ApiSuccess> {
    return fetchWithAuth("/api/account-settings", {
      method: "PUT",
      body: JSON.stringify(updates),
    });
  },

  isServerReachable(): boolean {
    return isServerReachable;
  },
};

export type { AppConfig };
