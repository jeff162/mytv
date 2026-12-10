/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import { API_PROTOCOL_HEADER, API_PROTOCOL_VERSION } from "./protocol";

export type SyncEntityType =
  | "accountSettings"
  | "contact"
  | "data"
  | "profile"
  | "recommendation"
  | "recommender"
  | "share"
  | "show"
  | "source"
  | "unknown";

export type SyncAction =
  | "accept"
  | "clear"
  | "create"
  | "decline"
  | "delete"
  | "import"
  | "refresh"
  | "request"
  | "send"
  | "update";

export interface SyncOperation {
  operationId: string;
  deviceId: string;
  profileId: string;
  entityType: SyncEntityType;
  entityId: string | null;
  action: SyncAction;
  payload: unknown;
  createdAt: number;
  appliedAt: number | null;
  request: {
    method: string;
    url: string;
  };
}

export interface OfflineRequestOptions {
  method?: string;
  headers?: Record<string, string>;
  body?: string;
}

export interface QueuedOfflineRequest {
  url: string;
  options: OfflineRequestOptions;
  timestamp: number;
  operation: SyncOperation;
}

const DEVICE_ID_KEY = "mytv_device_id";
const SYNC_QUEUE_KEY = "mytv_sync_queue";

export function getDeviceId(): string {
  const existing = localStorage.getItem(DEVICE_ID_KEY);
  if (existing) return existing;

  const deviceId = createId("device");
  localStorage.setItem(DEVICE_ID_KEY, deviceId);
  return deviceId;
}

export function createLocalEntityId(entityType: SyncEntityType): string {
  return createId(entityType);
}

export function createSyncOperation(
  url: string,
  options: OfflineRequestOptions,
  profileId: string,
): SyncOperation {
  const method = (options.method || "GET").toUpperCase();
  const route = classifyRoute(url, method, options.body);

  return {
    operationId: createId("op"),
    deviceId: getDeviceId(),
    profileId,
    entityType: route.entityType,
    entityId: route.entityId,
    action: route.action,
    payload: parsePayload(options.body),
    createdAt: Date.now(),
    appliedAt: null,
    request: {
      method,
      url: stripCacheBust(url),
    },
  };
}

export function queueOfflineRequest(
  url: string,
  options: OfflineRequestOptions,
  profileId: string,
): QueuedOfflineRequest {
  const item: QueuedOfflineRequest = {
    url,
    options,
    timestamp: Date.now(),
    operation: createSyncOperation(url, options, profileId),
  };
  const queue = readOfflineQueue();
  queue.push(item);
  writeOfflineQueue(queue);
  return item;
}

export function readOfflineQueue(): QueuedOfflineRequest[] {
  return parseQueue(localStorage.getItem(SYNC_QUEUE_KEY));
}

export function writeOfflineQueue(queue: QueuedOfflineRequest[]) {
  localStorage.setItem(SYNC_QUEUE_KEY, JSON.stringify(queue));
}

export function clearOfflineQueue() {
  localStorage.removeItem(SYNC_QUEUE_KEY);
}

function classifyRoute(
  url: string,
  method: string,
  body?: string,
): Pick<SyncOperation, "action" | "entityId" | "entityType"> {
  const segments = getPathSegments(url);
  const resource = segments[1] || "";
  const payload = parsePayload(typeof body === "string" ? body : undefined);
  const entityId = segments[2] || entityIdFromPayload(payload);

  if (resource === "shows" && entityId === "refresh") {
    return { entityType: "show", entityId: null, action: "refresh" };
  }
  if (resource === "recommendations" && segments[3] === "accept") {
    return { entityType: "recommendation", entityId, action: "accept" };
  }
  if (resource === "share") {
    return classifyShareRoute(segments, method);
  }
  if (resource === "export") {
    return { entityType: "data", entityId: null, action: "request" };
  }
  if (resource === "import") {
    return { entityType: "data", entityId: null, action: "import" };
  }
  if (resource === "data") {
    return { entityType: "data", entityId: null, action: "clear" };
  }

  return {
    entityType: entityTypeFromResource(resource),
    entityId,
    action: actionFromMethod(method),
  };
}

function classifyShareRoute(
  segments: string[],
  method: string,
): Pick<SyncOperation, "action" | "entityId" | "entityType"> {
  if (segments[2] === "send-local") {
    return { entityType: "share", entityId: null, action: "send" };
  }
  if (segments[2] === "inbox" && segments[4] === "accept") {
    return { entityType: "share", entityId: segments[3] || null, action: "accept" };
  }
  if (segments[2] === "inbox" && segments[4] === "decline") {
    return { entityType: "share", entityId: segments[3] || null, action: "decline" };
  }
  if (segments[2] === "bundle") {
    return { entityType: "share", entityId: null, action: "request" };
  }
  if (segments[2] === "import") {
    return { entityType: "share", entityId: null, action: "import" };
  }
  return { entityType: "share", entityId: segments[3] || null, action: actionFromMethod(method) };
}

function entityTypeFromResource(resource: string): SyncEntityType {
  switch (resource) {
    case "account-settings":
      return "accountSettings";
    case "contacts":
      return "contact";
    case "profiles":
      return "profile";
    case "recommendations":
      return "recommendation";
    case "recommenders":
      return "recommender";
    case "shows":
      return "show";
    case "sources":
      return "source";
    default:
      return "unknown";
  }
}

function actionFromMethod(method: string): SyncAction {
  switch (method) {
    case "POST":
      return "create";
    case "PATCH":
    case "PUT":
      return "update";
    case "DELETE":
      return "delete";
    default:
      return "request";
  }
}

function getPathSegments(url: string): string[] {
  try {
    return new URL(url, window.location.origin).pathname.split("/").filter(Boolean);
  } catch {
    return url.split("?")[0].split("/").filter(Boolean);
  }
}

function stripCacheBust(url: string): string {
  try {
    const parsed = new URL(url, window.location.origin);
    parsed.searchParams.delete("t");
    return `${parsed.pathname}${parsed.search}`;
  } catch {
    return url.replace(/([?&])t=[^&]*&?/, "$1").replace(/[?&]$/, "");
  }
}

function parsePayload(body: string | undefined): unknown {
  if (!body) return null;
  try {
    return JSON.parse(body);
  } catch {
    return body;
  }
}

function entityIdFromPayload(payload: unknown): string | null {
  return payload &&
    typeof payload === "object" &&
    !Array.isArray(payload) &&
    typeof (payload as { id?: unknown }).id === "string"
    ? (payload as { id: string }).id
    : null;
}

function parseQueue(raw: string | null): QueuedOfflineRequest[] {
  if (!raw) return [];
  try {
    const parsed = JSON.parse(raw);
    if (!Array.isArray(parsed)) return [];
    return parsed
      .map(normalizeQueueItem)
      .filter((item): item is QueuedOfflineRequest => item !== null);
  } catch {
    return [];
  }
}

function normalizeQueueItem(item: unknown): QueuedOfflineRequest | null {
  if (!item || typeof item !== "object") return null;
  const candidate = item as Partial<QueuedOfflineRequest>;
  if (typeof candidate.url !== "string" || !candidate.options) return null;

  const options = normalizeOptions(candidate.options);
  return upgradeQueuedRequest({
    url: candidate.url,
    options,
    timestamp: typeof candidate.timestamp === "number" ? candidate.timestamp : Date.now(),
    operation: candidate.operation || createSyncOperation(candidate.url, options, ""),
  });
}

// Converts a queued request to the next API protocol, keyed by the version it
// converts from: the step for 1 takes a request written under protocol 1 to
// protocol 2. A bump that changes a request the web app can queue adds its
// step here (src/lib/protocol.ts says when to bump). A step rewrites the
// request's url and body, and the operation's payload and request, to the new
// shapes; it may return null for a request the new protocol has no
// counterpart for, which drops it.
const QUEUED_REQUEST_UPGRADES: Record<
  number,
  (item: QueuedOfflineRequest) => QueuedOfflineRequest | null
> = {};

// The protocol a queued request was written under, from the header it was
// queued with. Requests queued before the protocol existed have none, and are
// in protocol 1's shapes.
export function queuedRequestProtocol(item: QueuedOfflineRequest): number {
  const recorded = Number(item.options.headers?.[API_PROTOCOL_HEADER]);
  return Number.isInteger(recorded) && recorded > 0 ? recorded : 1;
}

// Brings a queued request up to this build's protocol, one step per version.
// Without a step for some version the request keeps the version it reached,
// and the server refuses it rather than reading an old shape as a new one.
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
