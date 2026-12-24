/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// The web app's offline queue: writes made while the server can't be reached,
// kept in localStorage and sent in order when it can (processSyncQueue in
// src/lib/api.ts). The web app keeps no data of its own, so unlike Flutter's
// queue these are the HTTP requests themselves, replayed as they were made.
//
// - A queued request is removed only once the server has answered it, so a
//   tab closed or reloaded mid-replay loses nothing. One tab replays at a
//   time (claimQueue), and a request sent twice anyway, because its first
//   send was applied but never answered, changes nothing the second time:
//   creates carry the id the page made, deletes of a missing row succeed,
//   and an edit carries its edit time.
// - Order is kept: while anything is queued, a new write goes to the back of
//   the queue instead of to the server, so it can't be overtaken by an
//   older one.
// - Each request carries the time of the edit and the sync generations it
//   was made under (src/lib/replayHeaders.ts), so the server gives each
//   field to the newest edit and refuses a change to data restored or wiped
//   since. The server's refusals are dropped and reported, never retried.
// - Each request also keeps the protocol it was written under, and a bump
//   converts queued requests (QUEUED_REQUEST_UPGRADES).

import { API_PROTOCOL_HEADER, API_PROTOCOL_VERSION } from "./protocol";
import {
  EDITED_AT_HEADER,
  HOUSEHOLD_GENERATION_HEADER,
  PROFILE_GENERATION_HEADER,
} from "./replayHeaders";

export interface OfflineRequestOptions {
  method?: string;
  headers?: Record<string, string>;
  body?: string;
}

export interface QueuedOfflineRequest {
  id: string;
  url: string;
  options: OfflineRequestOptions;
  timestamp: number;
}

const SYNC_QUEUE_KEY = "mytv_sync_queue";
const UNREADABLE_QUEUE_KEY = "mytv_sync_queue_unreadable";
const GENERATIONS_KEY = "mytv_sync_generations";
const QUEUE_CLAIM_KEY = "mytv_sync_queue_claim";
const TAB_ID = createId("tab");

export function createLocalEntityId(
  entityType: "contact" | "profile" | "recommendation" | "show" | "source",
): string {
  return createId(entityType);
}

/** Queues a write made at [editedAt] by [profileId]. */
export function queueOfflineRequest(
  url: string,
  options: OfflineRequestOptions,
  profileId: string,
  editedAt: number,
): QueuedOfflineRequest {
  const generations = profileId ? readGenerations()[profileId] : undefined;
  const item: QueuedOfflineRequest = {
    id: createId("op"),
    url,
    options: {
      ...options,
      headers: {
        ...options.headers,
        [EDITED_AT_HEADER]: String(editedAt),
        ...(generations
          ? {
              [PROFILE_GENERATION_HEADER]: String(generations.profile),
              [HOUSEHOLD_GENERATION_HEADER]: String(generations.householdSources),
            }
          : {}),
      },
    },
    timestamp: editedAt,
  };
  const queue = readOfflineQueue();
  queue.push(item);
  writeOfflineQueue(queue);
  return item;
}

// What can't be read of the stored queue, a whole value or one request, is
// moved to UNREADABLE_QUEUE_KEY as it is read. Every change to the queue
// writes back what was read, so it would otherwise be lost, and a value that
// can't be read at all would be replaced by a queue holding only the next
// request.
export function readOfflineQueue(): QueuedOfflineRequest[] {
  const raw = localStorage.getItem(SYNC_QUEUE_KEY);
  const { queue, unreadable } = parseQueue(raw);
  if (unreadable.length > 0) setAside(unreadable);
  // Requests queued by an older build have no id, and removing one by id
  // needs it to stay the same between reads.
  const missingIds = queue.some((item) => item.id === "");
  for (const item of queue) if (!item.id) item.id = createId("op");
  if (unreadable.length > 0 || missingIds) writeOfflineQueue(queue);
  return queue;
}

function setAside(entries: string[]) {
  const stored = localStorage.getItem(UNREADABLE_QUEUE_KEY);
  let kept: unknown[] = [];
  try {
    const parsed = JSON.parse(stored ?? "[]");
    kept = Array.isArray(parsed) ? parsed : [stored];
  } catch {
    kept = [stored];
  }
  // An entry already kept is the same one read again: its queue wasn't
  // rewritten (the write failed), or another tab read it first.
  const added = entries.filter((entry) => !kept.includes(entry));
  if (added.length > 0) {
    localStorage.setItem(UNREADABLE_QUEUE_KEY, JSON.stringify([...kept, ...added]));
  }
  console.error(`Moved what could not be read of the offline queue to ${UNREADABLE_QUEUE_KEY}.`);
}

export function removeQueuedRequest(id: string) {
  writeOfflineQueue(readOfflineQueue().filter((item) => item.id !== id));
}

function writeOfflineQueue(queue: QueuedOfflineRequest[]) {
  if (queue.length === 0) localStorage.removeItem(SYNC_QUEUE_KEY);
  else localStorage.setItem(SYNC_QUEUE_KEY, JSON.stringify(queue));
}

// --- Sync generations ---

interface Generations {
  profile: number;
  householdSources: number;
}

/** Keeps the generations an answer for [profileId] carries, if it has them. */
export function rememberGenerations(profileId: string, headers: Headers) {
  const profile = Number(headers.get(PROFILE_GENERATION_HEADER) ?? NaN);
  const householdSources = Number(headers.get(HOUSEHOLD_GENERATION_HEADER) ?? NaN);
  if (!profileId || !Number.isInteger(profile) || !Number.isInteger(householdSources)) return;
  const all = readGenerations();
  const known = all[profileId];
  if (known?.profile === profile && known.householdSources === householdSources) return;
  all[profileId] = { profile, householdSources };
  localStorage.setItem(GENERATIONS_KEY, JSON.stringify(all));
}

function readGenerations(): Record<string, Generations> {
  try {
    const parsed = JSON.parse(localStorage.getItem(GENERATIONS_KEY) ?? "{}");
    return parsed && typeof parsed === "object" && !Array.isArray(parsed) ? parsed : {};
  } catch {
    return {};
  }
}

// --- One tab replays at a time ---
//
// A claim in localStorage rather than the Web Locks API, which browsers offer
// only over HTTPS, and the web app is also served over plain HTTP. Two tabs
// can still both claim in the same instant; that only sends some requests
// twice, which the queue tolerates (see the top of this file). A claim runs
// out after [ms], so a tab closed mid-replay doesn't hold the queue.

/** Claims, or renews this tab's claim on, the queue; false if another tab holds it. */
export function claimQueue(ms: number): boolean {
  const now = Date.now();
  try {
    const held = JSON.parse(localStorage.getItem(QUEUE_CLAIM_KEY) ?? "null");
    if (held && held.tab !== TAB_ID && typeof held.until === "number" && held.until > now) {
      return false;
    }
  } catch {
    // An unreadable claim holds nothing.
  }
  localStorage.setItem(QUEUE_CLAIM_KEY, JSON.stringify({ tab: TAB_ID, until: now + ms }));
  return true;
}

export function releaseQueue() {
  try {
    const held = JSON.parse(localStorage.getItem(QUEUE_CLAIM_KEY) ?? "null");
    if (held?.tab !== TAB_ID) return;
  } catch {
    // Unreadable: remove it.
  }
  localStorage.removeItem(QUEUE_CLAIM_KEY);
}

/** Whether a storage event says another tab released its claim. */
export function isQueueRelease(event: StorageEvent): boolean {
  return event.key === QUEUE_CLAIM_KEY && event.newValue === null;
}

// --- Reading and converting stored requests ---

// The requests of the stored queue, brought up to this build's protocol, and
// what can't be read of it. A request a conversion step drops is in neither.
function parseQueue(raw: string | null): {
  queue: QueuedOfflineRequest[];
  unreadable: string[];
} {
  const queue: QueuedOfflineRequest[] = [];
  const unreadable: string[] = [];
  if (!raw) return { queue, unreadable };
  let parsed: unknown;
  try {
    parsed = JSON.parse(raw);
  } catch {
    parsed = null;
  }
  if (!Array.isArray(parsed)) return { queue, unreadable: [raw] };
  for (const entry of parsed) {
    const item = readQueueItem(entry);
    if (!item) unreadable.push(JSON.stringify(entry));
    else {
      const upgraded = upgradeQueuedRequest(item);
      if (upgraded) queue.push(upgraded);
    }
  }
  return { queue, unreadable };
}

function readQueueItem(item: unknown): QueuedOfflineRequest | null {
  if (!item || typeof item !== "object") return null;
  const candidate = item as Partial<QueuedOfflineRequest>;
  if (typeof candidate.url !== "string" || !candidate.options) return null;

  return {
    id: typeof candidate.id === "string" ? candidate.id : "",
    url: candidate.url,
    options: normalizeOptions(candidate.options),
    timestamp: typeof candidate.timestamp === "number" ? candidate.timestamp : Date.now(),
  };
}

// Converts a queued request to the next API protocol, keyed by the version it
// converts from: the step for 1 takes a request written under protocol 1 to
// protocol 2. A bump that changes a request the web app can queue adds its
// step here (src/lib/protocol.ts says when to bump). A step rewrites the
// request's url and body to the new shapes; it may return null for a request
// the new protocol has no counterpart for, which drops it.
const QUEUED_REQUEST_UPGRADES: Record<
  number,
  (item: QueuedOfflineRequest) => QueuedOfflineRequest | null
> = {
  // Protocol 3 has no account (ADR-013): requests stop sending
  // `x-account-id`, and the account settings are gone.
  2: (item) => {
    if (item.url.split("?")[0] === "/api/account-settings") return null;
    const { "x-account-id": _account, ...headers } = item.options.headers ?? {};
    return { ...item, options: { ...item.options, headers } };
  },
  // Protocol 4 syncs titles on their own (ADR-027), which the web app's
  // requests never did. A refresh is no longer queued: opening the app
  // makes its own.
  3: (item) => (item.url.split("?")[0] === "/api/shows/refresh" ? null : item),
  // Protocol 5 answers a device's refused change with the server's row
  // (ADR-022). The web app's requests are as they were.
  4: (item) => item,
  // Protocol 6 names a profile's device fields for who it belongs to
  // (`ownerKind` for `originKind`, and so on). The web app's requests never
  // send them.
  5: (item) => item,
  // Protocol 7 lets a device's private profiles use the household source
  // list (ADR-007). The web app has none.
  6: (item) => item,
};

// The protocol a queued request was written under, from the header it was
// queued with. Requests queued before the protocol existed have none, and are
// in protocol 1's shapes.
export function queuedRequestProtocol(item: QueuedOfflineRequest): number {
  const recorded = Number(item.options.headers?.[API_PROTOCOL_HEADER]);
  return Number.isInteger(recorded) && recorded > 0 ? recorded : 1;
}

// Brings a queued request up to this build's protocol, one step per version.
// Without a step for some version the request keeps the version it reached,
// and the server refuses it rather than reading an old shape as a new one;
// the replay then drops it and says so.
export function upgradeQueuedRequest(
  item: QueuedOfflineRequest,
  upgrades = QUEUED_REQUEST_UPGRADES,
  target = API_PROTOCOL_VERSION,
): QueuedOfflineRequest | null {
  let current: QueuedOfflineRequest | null = item;
  let version = queuedRequestProtocol(item);
  while (current && version < target) {
    const step = upgrades[version];
    if (!step) break;
    current = step(current);
    version += 1;
    if (current) {
      current = {
        ...current,
        options: {
          ...current.options,
          headers: { ...current.options.headers, [API_PROTOCOL_HEADER]: String(version) },
        },
      };
    }
  }
  return current;
}

function normalizeOptions(options: unknown): OfflineRequestOptions {
  if (!options || typeof options !== "object") return {};
  const candidate = options as OfflineRequestOptions;
  return {
    method: candidate.method,
    headers: candidate.headers,
    body: typeof candidate.body === "string" ? candidate.body : undefined,
  };
}

function createId(prefix: string): string {
  if (globalThis.crypto?.randomUUID) {
    return `${prefix}-${globalThis.crypto.randomUUID()}`;
  }
  return `${prefix}-${Date.now()}-${Math.random().toString(36).slice(2)}`;
}
