/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// One-time upgrade of browser storage to epoch-millisecond timestamps,
// matching server schema 20. Before it, the local library snapshot, queued
// local operations, the offline request queue and the Recs "last seen"
// marker held ISO or SQLite-format strings, and the server now rejects sync
// operations that carry them. Runs before the app reads storage. Remove at
// 1.0, when browsers from before schema 20 stop being supported.

const UPGRADE_KEY = "mytv_storage_epoch_ms";

const LIBRARY_PREFIX = "mytv_local_library_";
const LIBRARY_SEEDED_PREFIX = "mytv_local_library_seeded_";
const OPS_PREFIX = "mytv_local_ops_";
const OFFLINE_QUEUE_KEY = "mytv_sync_queue";
const PENDING_SEEN_PREFIX = "mytv_last_seen_pending_";

const TIMESTAMP_FIELDS = [
  "createdAt",
  "updatedAt",
  "lastWatchedAt",
  "suspendedAt",
  "receivedAt",
  "sentAt",
  "appliedAt",
];

const SQLITE_DATETIME = /^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}(\.\d+)?$/;
const ZONELESS_ISO = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}(:\d{2}(\.\d+)?)?$/;

// Stored strings were UTC; zone-less ones are read as UTC rather than
// local time. Unreadable values become null.
function legacyToEpochMs(value: unknown): number | null {
  if (typeof value === "number" && Number.isFinite(value)) return Math.round(value);
  if (typeof value !== "string" || value === "") return null;
  let text = value.trim();
  if (SQLITE_DATETIME.test(text)) text = `${text.replace(" ", "T")}Z`;
  else if (ZONELESS_ISO.test(text)) text = `${text}Z`;
  const ms = Date.parse(text);
  return Number.isNaN(ms) ? null : ms;
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return !!value && typeof value === "object" && !Array.isArray(value);
}

function convertFields(row: unknown): unknown {
  if (!isRecord(row)) return row;
  const converted: Record<string, unknown> = { ...row };
  for (const field of TIMESTAMP_FIELDS) {
    if (field in converted) converted[field] = legacyToEpochMs(converted[field]);
  }
  return converted;
}

function convertOperation(operation: unknown): unknown {
  if (!isRecord(operation)) return operation;
  const converted = convertFields(operation) as Record<string, unknown>;
  // An operation without a readable creation time still needs one to push.
  converted.createdAt = converted.createdAt ?? Date.now();
  converted.payload = convertFields(operation.payload);
  return converted;
}

function convertOfflineItem(item: unknown): unknown {
  if (!isRecord(item)) return item;
  const converted: Record<string, unknown> = {
    ...item,
    operation: convertOperation(item.operation),
  };
  const options = item.options;
  if (isRecord(options) && typeof options.body === "string") {
    try {
      const body: unknown = JSON.parse(options.body);
      converted.options = { ...options, body: JSON.stringify(convertFields(body)) };
    } catch {
      // A non-JSON body carries no timestamps.
    }
  }
  return converted;
}

function rewriteJson(storage: Storage, key: string, convert: (value: unknown) => unknown) {
  const raw = storage.getItem(key);
  if (!raw) return;
  try {
    storage.setItem(key, JSON.stringify(convert(JSON.parse(raw))));
  } catch {
    // Unparseable entries are already ignored by their readers.
  }
}

export function upgradeStoredTimestamps(storage: Storage = localStorage): void {
  if (storage.getItem(UPGRADE_KEY) === "1") return;

  const keys = Array.from({ length: storage.length }, (_, index) => storage.key(index)).filter(
    (key): key is string => key !== null,
  );
  for (const key of keys) {
    if (key.startsWith(LIBRARY_PREFIX) && !key.startsWith(LIBRARY_SEEDED_PREFIX)) {
      rewriteJson(storage, key, (snapshot) => {
        if (!isRecord(snapshot)) return snapshot;
        const converted: Record<string, unknown> = { ...snapshot };
        for (const [field, rows] of Object.entries(snapshot)) {
          if (Array.isArray(rows)) converted[field] = rows.map(convertFields);
        }
        return converted;
      });
    } else if (key.startsWith(OPS_PREFIX)) {
      rewriteJson(storage, key, (ops) => (Array.isArray(ops) ? ops.map(convertOperation) : ops));
    } else if (key === OFFLINE_QUEUE_KEY) {
      rewriteJson(storage, key, (queue) =>
        Array.isArray(queue) ? queue.map(convertOfflineItem) : queue,
      );
    } else if (key.startsWith(PENDING_SEEN_PREFIX)) {
      const ms = legacyToEpochMs(storage.getItem(key));
      if (ms === null) storage.removeItem(key);
      else storage.setItem(key, String(ms));
    }
  }

  storage.setItem(UPGRADE_KEY, "1");
}

// One-time move of saved answers (`mytv_fallback_<path>`) to per-profile
// keys (`mytv_fallback_<profileId>:<path>`). The old copies were made by the
// profile still selected, so they move to its key rather than being
// dropped, which would leave the first offline start after the upgrade
// empty. Copies of answers no longer saved (backup exports, which could be
// large, and searches) are removed. Remove at 1.0, with the upgrade above.
const FALLBACK_UPGRADE_KEY = "mytv_fallback_by_profile";
const OLD_FALLBACK_PREFIX = "mytv_fallback_/";
const NOT_SAVED_ANY_MORE = ["/api/export", "/api/tmdb/search"];

export function upgradeSavedAnswers(storage: Storage = localStorage): void {
  if (storage.getItem(FALLBACK_UPGRADE_KEY) === "1") return;

  const profileId = storage.getItem("mytv_profile_id") || "";
  const keys = Array.from({ length: storage.length }, (_, index) => storage.key(index)).filter(
    (key): key is string => key !== null && key.startsWith(OLD_FALLBACK_PREFIX),
  );
  for (const key of keys) {
    const path = key.slice("mytv_fallback_".length);
    const value = storage.getItem(key);
    storage.removeItem(key);
    if (value === null || NOT_SAVED_ANY_MORE.includes(path)) continue;
    const newKey = `mytv_fallback_${profileId}:${path}`;
    if (storage.getItem(newKey) === null) storage.setItem(newKey, value);
  }

  storage.setItem(FALLBACK_UPGRADE_KEY, "1");
}
