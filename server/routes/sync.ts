/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import { Router, type Response } from "express";
import { db } from "../db";
import { authMiddleware, type AuthedRequest } from "../auth";
import { requireDeviceJoinPassword } from "../deviceJoinAuth";
import type { SyncDeviceRow, SyncOperationRow } from "../db/types";
import { applySyncOperation } from "../services/syncApplier";
import {
  generationScopeForOperation,
  getSyncGenerations,
  type SyncGenerations,
} from "../services/syncGenerations";
import { findInvalidTimestampField, isEpochMs } from "../timestamps";

interface IncomingSyncOperation {
  operationId?: unknown;
  deviceId?: unknown;
  profileId?: unknown;
  entityType?: unknown;
  entityId?: unknown;
  action?: unknown;
  payload?: unknown;
  createdAt?: unknown;
  appliedAt?: unknown;
  request?: {
    method?: unknown;
    url?: unknown;
  };
}

const router = Router();

// Sync carries one profile's data, so it is refused for a profile this
// server does not have. Without this a device-only profile's data was
// stored under an id no profile list shows: invisible to the web and
// to sharing. A device adds its profile first (`POST /api/profiles`
// with the profile's id), then syncs.
router.use("/api/sync", authMiddleware, (req: AuthedRequest, res, next) => {
  const known = req.profileId
    ? db.prepare("SELECT id FROM profiles WHERE id = ?").get(req.profileId)
    : undefined;
  if (!known) {
    return res
      .status(404)
      .json({ error: "This profile isn't on this server.", profileNotFound: true });
  }
  next();
});

const MAX_PULL_LIMIT = 500;
const DEFAULT_PULL_LIMIT = 100;
const DEFAULT_SYNC_DEVICE_ACTIVE_DAYS = 30;
const TIMESTAMP_FORMAT_ERROR =
  "timestamps must be epoch milliseconds; this app version is too old for the server";
const RESET_ERRORS: Record<keyof SyncGenerations, string> = {
  profile: "profile was reset on the server; reload required",
  householdSources: "household sources were reset on the server; reload required",
};

router.post("/api/sync/devices", authMiddleware, (req: AuthedRequest, res) => {
  if (!req.accountId || !req.profileId) {
    return res
      .status(400)
      .json({ error: "A profile must be selected before registering a device." });
  }
  const accountId = req.accountId;
  const profileId = req.profileId;
  const deviceId = asString(req.body?.deviceId);
  if (!deviceId) return res.status(400).json({ error: "deviceId is required." });
  if (!authorizeUnknownDevice(req, res, accountId, profileId, deviceId)) return;

  ensureDevice(accountId, profileId, deviceId, asString(req.body?.name));

  const device = getDevice(accountId, profileId, deviceId);
  return res.json({ success: true, device });
});

router.get("/api/sync/devices", authMiddleware, (req: AuthedRequest, res) => {
  if (!req.accountId || !req.profileId) {
    return res.status(400).json({ error: "A profile must be selected before listing devices." });
  }
  const devices = db
    .prepare(
      `
    SELECT *
    FROM sync_devices
    WHERE accountId = ? AND profileId = ?
    ORDER BY lastSeenAt DESC
  `,
    )
    .all(req.accountId, req.profileId) as SyncDeviceRow[];

  return res.json({ success: true, devices });
});

router.patch("/api/sync/devices/:deviceId/cursor", authMiddleware, (req: AuthedRequest, res) => {
  if (!req.accountId || !req.profileId) {
    return res
      .status(400)
      .json({ error: "A profile must be selected before updating a sync cursor." });
  }
  const accountId = req.accountId;
  const profileId = req.profileId;
  const deviceId = req.params.deviceId;
  const cursor = parseNonNegativeInt(req.body?.cursor, -1);
  if (cursor < 0) return res.status(400).json({ error: "cursor must be a non-negative number." });
  if (!authorizeUnknownDevice(req, res, accountId, profileId, deviceId)) return;

  ensureDevice(accountId, profileId, deviceId, null);
  db.prepare(
    `
    UPDATE sync_devices
    SET lastPulledSequence = MAX(lastPulledSequence, ?),
        lastSeenAt = ?,
        updatedAt = ?
    WHERE accountId = ? AND profileId = ? AND deviceId = ?
  `,
  ).run(cursor, Date.now(), Date.now(), accountId, profileId, deviceId);
  const purgedOperations = purgeAcknowledgedSyncOperations(accountId, profileId);

  const device = getDevice(accountId, profileId, deviceId);
  return res.json({ success: true, device, purgedOperations });
});

// The profile's current sync generations, read before a device pushes or
// pulls so it can tell whether the server's data was replaced since its
// last sync. It does not mark the device as seen: a device away long
// enough to be inactive must still be found inactive by the push or
// pull that follows.
router.get("/api/sync/generations", authMiddleware, (req: AuthedRequest, res) => {
  if (!req.accountId || !req.profileId) {
    return res.status(400).json({ error: "A profile must be selected before syncing." });
  }
  return res.json({ success: true, generations: getSyncGenerations(req.accountId, req.profileId) });
});

router.post("/api/sync/push", authMiddleware, (req: AuthedRequest, res) => {
  if (!req.accountId || !req.profileId) {
    return res.status(400).json({ error: "A profile must be selected before syncing." });
  }
  const accountId = req.accountId;
  const profileId = req.profileId;

  const operations = parseOperations(req.body?.operations);
  if (!operations) {
    return res.status(400).json({ error: "Expected body.operations to be an array." });
  }
  const pushingDeviceId = asString(req.body?.deviceId);
  const incomingDeviceIds = new Set<string>();
  if (pushingDeviceId) incomingDeviceIds.add(pushingDeviceId);
  operations.forEach((operation) => {
    const deviceId = asString(operation.deviceId);
    if (deviceId) incomingDeviceIds.add(deviceId);
  });
  for (const deviceId of incomingDeviceIds) {
    if (!authorizeUnknownDevice(req, res, accountId, profileId, deviceId)) return;
  }

  const inactiveDeviceId = Array.from(incomingDeviceIds).find((deviceId) => {
    const device = getDevice(accountId, profileId, deviceId);
    return device ? isDeviceInactive(device) : false;
  });
  if (inactiveDeviceId) {
    const cursor = getLatestSequence(accountId, profileId);
    return res.json({
      success: true,
      accepted: 0,
      applied: 0,
      storedOnly: 0,
      skipped: operations.length,
      errors: operations.map((operation) => ({
        operationId: asString(operation.operationId),
        error: "device inactive; snapshot required",
      })),
      cursor,
      deviceInactive: true,
      snapshotRequired: true,
      generations: getSyncGenerations(accountId, profileId),
    });
  }

  // A device sends the generations it last synced against (see
  // server/services/syncGenerations.ts). One that differs is holding
  // data the server replaced, so its changes for that scope are refused
  // and not stored. A generation left out (a first sync, or an app from
  // before generations) is not checked.
  const generations = getSyncGenerations(accountId, profileId);
  const knownGenerations = parseKnownGenerations(req.body?.generations);
  const resetRequired = {
    profile: differsFrom(knownGenerations.profile, generations.profile),
    householdSources: differsFrom(knownGenerations.householdSources, generations.householdSources),
  };

  if (pushingDeviceId)
    ensureDevice(accountId, profileId, pushingDeviceId, asString(req.body?.deviceName));

  const insert = db.prepare(`
    INSERT OR IGNORE INTO sync_operations (
      operationId,
      accountId,
      profileId,
      deviceId,
      entityType,
      entityId,
      action,
      payload,
      createdAt,
      appliedAt,
      requestMethod,
      requestUrl
    )
    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
  `);

  let accepted = 0;
  let applied = 0;
  let skipped = 0;
  let storedOnly = 0;
  const errors: Array<{ operationId: string | null; error: string }> = [];

  const transaction = db.transaction(() => {
    for (const operation of operations) {
      const normalized = normalizeOperation(operation, profileId);
      if (!normalized.ok) {
        errors.push({ operationId: normalized.operationId, error: normalized.error });
        continue;
      }
      ensureDevice(accountId, profileId, normalized.operation.deviceId, null);

      const scope = generationScopeForOperation(accountId, normalized.operation.entityType);
      if (resetRequired[scope]) {
        skipped++;
        errors.push({ operationId: normalized.operation.operationId, error: RESET_ERRORS[scope] });
        continue;
      }

      const result = insert.run(
        normalized.operation.operationId,
        accountId,
        profileId,
        normalized.operation.deviceId,
        normalized.operation.entityType,
        normalized.operation.entityId,
        normalized.operation.action,
        JSON.stringify(normalized.operation.payload ?? null),
        normalized.operation.createdAt,
        normalized.operation.appliedAt,
        normalized.operation.requestMethod,
        normalized.operation.requestUrl,
      );

      if (result.changes === 0) {
        skipped++;
        continue;
      }

      accepted++;
      const applyResult = applySyncOperation(normalized.operation, { accountId, profileId });
      if (applyResult.status === "applied") {
        applied++;
        const appliedAt = Date.now();
        if (applyResult.canonicalPayload) {
          db.prepare(
            "UPDATE sync_operations SET payload = ?, appliedAt = ? WHERE operationId = ?",
          ).run(
            JSON.stringify(applyResult.canonicalPayload),
            appliedAt,
            normalized.operation.operationId,
          );
        } else {
          db.prepare("UPDATE sync_operations SET appliedAt = ? WHERE operationId = ?").run(
            appliedAt,
            normalized.operation.operationId,
          );
        }
      } else if (isRejectedSyncOperation(applyResult.reason)) {
        skipped++;
        errors.push({
          operationId: normalized.operation.operationId,
          error: applyResult.reason ?? "sync operation rejected",
        });
        db.prepare("DELETE FROM sync_operations WHERE operationId = ?").run(
          normalized.operation.operationId,
        );
      } else {
        storedOnly++;
      }
    }
  });

  try {
    transaction();
  } catch (error) {
    console.error("[sync] Failed to push sync operations:", error);
    return res.status(500).json({ error: "Failed to push sync operations." });
  }

  const cursor = getLatestSequence(accountId, profileId);
  return res.json({
    success: true,
    accepted,
    applied,
    storedOnly,
    skipped,
    errors,
    cursor,
    deviceInactive: false,
    snapshotRequired: false,
    generations,
    resetRequired,
  });
});

router.get("/api/sync/pull", authMiddleware, (req: AuthedRequest, res) => {
  if (!req.accountId || !req.profileId) {
    return res.status(400).json({ error: "A profile must be selected before syncing." });
  }
  const accountId = req.accountId;
  const profileId = req.profileId;

  const since = parseNonNegativeInt(req.query.since, 0);
  const limit = Math.min(parseNonNegativeInt(req.query.limit, DEFAULT_PULL_LIMIT), MAX_PULL_LIMIT);
  const deviceId = typeof req.query.deviceId === "string" ? req.query.deviceId : "";
  const excludeDeviceId =
    typeof req.query.excludeDeviceId === "string" ? req.query.excludeDeviceId : deviceId;
  const device = deviceId ? getDevice(accountId, profileId, deviceId) : null;
  const deviceInactive = device ? isDeviceInactive(device) : false;
  const deviceCursor = device?.lastPulledSequence ?? 0;
  const effectiveSince = Math.max(since, deviceCursor);
  const firstRetainedSequence = getFirstRetainedSequence(accountId, profileId);
  const snapshotRequired =
    deviceInactive ||
    (firstRetainedSequence !== null && effectiveSince < firstRetainedSequence - 1);

  const rows = db
    .prepare(
      `
    SELECT *
    FROM sync_operations
    WHERE accountId = ?
      AND profileId = ?
      AND sequence > ?
      AND (? = '' OR deviceId != ?)
    ORDER BY sequence ASC
    LIMIT ?
  `,
    )
    .all(
      accountId,
      profileId,
      effectiveSince,
      excludeDeviceId,
      excludeDeviceId,
      limit,
    ) as SyncOperationRow[];

  const operations = rows.map(rowToOperation);
  const latestSequence = getLatestSequence(accountId, profileId);
  const hasMore = rows.length === limit;
  const cursor = hasMore ? rows[rows.length - 1].sequence : latestSequence;

  if (deviceId) {
    if (!authorizeUnknownDevice(req, res, accountId, profileId, deviceId)) return;
    ensureDevice(accountId, profileId, deviceId, null);
  }

  return res.json({
    success: true,
    cursor,
    latestSequence,
    hasMore,
    firstRetainedSequence,
    snapshotRequired,
    deviceInactive,
    generations: getSyncGenerations(accountId, profileId),
    operations,
  });
});

function isRejectedSyncOperation(reason: string | undefined): boolean {
  return (
    typeof reason === "string" &&
    (reason.startsWith("stale ") ||
      reason.startsWith("invalid source relationship:") ||
      reason === "duplicate source name")
  );
}

function authorizeUnknownDevice(
  req: AuthedRequest,
  res: Response,
  accountId: string,
  profileId: string,
  deviceId: string,
): boolean {
  if (getDevice(accountId, profileId, deviceId)) return true;
  return requireDeviceJoinPassword(req, res);
}

function ensureDevice(accountId: string, profileId: string, deviceId: string, name: string | null) {
  const now = Date.now();
  db.prepare(
    `
    INSERT INTO sync_devices (deviceId, accountId, profileId, name, createdAt, lastSeenAt, updatedAt)
    VALUES (?, ?, ?, ?, ?, ?, ?)
    ON CONFLICT(deviceId, accountId, profileId) DO UPDATE SET
      name = COALESCE(excluded.name, sync_devices.name),
      lastSeenAt = excluded.lastSeenAt,
      updatedAt = excluded.updatedAt
  `,
  ).run(deviceId, accountId, profileId, name, now, now, now);
}

function getDevice(accountId: string, profileId: string, deviceId: string): SyncDeviceRow | null {
  return (
    (db
      .prepare(
        `
    SELECT *
    FROM sync_devices
    WHERE accountId = ? AND profileId = ? AND deviceId = ?
  `,
      )
      .get(accountId, profileId, deviceId) as SyncDeviceRow | undefined) ?? null
  );
}

function purgeAcknowledgedSyncOperations(accountId: string, profileId: string): number {
  const floor = getActiveDeviceCursorFloor(accountId, profileId);
  if (floor === null) return 0;
  const result = db
    .prepare(
      `
    DELETE FROM sync_operations
    WHERE accountId = ?
      AND profileId = ?
      AND sequence <= ?
  `,
    )
    .run(accountId, profileId, floor);
  return result.changes;
}

function getActiveDeviceCursorFloor(accountId: string, profileId: string): number | null {
  const row = db
    .prepare(
      `
    SELECT MIN(lastPulledSequence) AS sequence
    FROM sync_devices
    WHERE accountId = ?
      AND profileId = ?
      AND lastSeenAt >= ?
  `,
    )
    .get(accountId, profileId, Date.now() - syncDeviceActiveMs()) as { sequence: number | null };
  return row.sequence ?? null;
}

function isDeviceInactive(device: SyncDeviceRow): boolean {
  return Date.now() - device.lastSeenAt > syncDeviceActiveMs();
}

function syncDeviceActiveMs(): number {
  return syncDeviceActiveDays() * 24 * 60 * 60 * 1000;
}

function syncDeviceActiveDays(): number {
  const raw = process.env.MYTV_SYNC_DEVICE_ACTIVE_DAYS;
  const parsed = raw ? Number.parseInt(raw, 10) : NaN;
  return Number.isFinite(parsed) && parsed > 0 ? parsed : DEFAULT_SYNC_DEVICE_ACTIVE_DAYS;
}

function parseKnownGenerations(value: unknown): Partial<SyncGenerations> {
  if (!value || typeof value !== "object") return {};
  const known: Partial<SyncGenerations> = {};
  for (const key of ["profile", "householdSources"] as const) {
    const generation = (value as Record<string, unknown>)[key];
    if (typeof generation === "number" && Number.isInteger(generation) && generation >= 0) {
      known[key] = generation;
    }
  }
  return known;
}

// Any difference counts, not only a lower number: a database file
// restored from an older copy can leave a device ahead of the server.
function differsFrom(known: number | undefined, current: number): boolean {
  return known !== undefined && known !== current;
}

function parseOperations(value: unknown): IncomingSyncOperation[] | null {
  return Array.isArray(value) ? (value as IncomingSyncOperation[]) : null;
}

function normalizeOperation(
  operation: IncomingSyncOperation,
  activeProfileId: string,
):
  | { ok: true; operation: NormalizedSyncOperation }
  | { ok: false; operationId: string | null; error: string } {
  const operationId = asString(operation.operationId);
  if (!operationId) return { ok: false, operationId: null, error: "operationId is required." };

  const profileId = asString(operation.profileId);
  if (!profileId) return { ok: false, operationId, error: "profileId is required." };
  if (profileId !== activeProfileId) {
    return { ok: false, operationId, error: "operation profileId does not match active profile." };
  }

  const deviceId = asString(operation.deviceId);
  if (!deviceId) return { ok: false, operationId, error: "deviceId is required." };

  const entityType = asString(operation.entityType);
  if (!entityType) return { ok: false, operationId, error: "entityType is required." };

  const action = asString(operation.action);
  if (!action) return { ok: false, operationId, error: "action is required." };

  // Timestamps are epoch milliseconds end to end. A client still
  // sending ISO text (an app older than schema 20) is refused here
  // rather than storing values that later comparisons would misread.
  const createdAt = operation.createdAt ?? Date.now();
  const appliedAt = operation.appliedAt ?? null;
  if (!isEpochMs(createdAt) || (appliedAt !== null && !isEpochMs(appliedAt))) {
    return { ok: false, operationId, error: TIMESTAMP_FORMAT_ERROR };
  }
  const payload = operation.payload ?? null;
  if (payload && typeof payload === "object" && !Array.isArray(payload)) {
    if (findInvalidTimestampField(payload as Record<string, unknown>)) {
      return { ok: false, operationId, error: TIMESTAMP_FORMAT_ERROR };
    }
  }

  return {
    ok: true,
    operation: {
      operationId,
      profileId,
      deviceId,
      entityType,
      entityId: asString(operation.entityId),
      action,
      payload,
      createdAt,
      appliedAt,
      requestMethod: asString(operation.request?.method),
      requestUrl: asString(operation.request?.url),
    },
  };
}

interface NormalizedSyncOperation {
  operationId: string;
  profileId: string;
  deviceId: string;
  entityType: string;
  entityId: string | null;
  action: string;
  payload: unknown;
  createdAt: number;
  appliedAt: number | null;
  requestMethod: string | null;
  requestUrl: string | null;
}

function rowToOperation(row: SyncOperationRow) {
  return {
    sequence: row.sequence,
    operationId: row.operationId,
    deviceId: row.deviceId,
    profileId: row.profileId,
    entityType: row.entityType,
    entityId: row.entityId,
    action: row.action,
    payload: parsePayload(row.payload),
    createdAt: row.createdAt,
    receivedAt: row.receivedAt,
    appliedAt: row.appliedAt,
    request: {
      method: row.requestMethod,
      url: row.requestUrl,
    },
  };
}

function getLatestSequence(accountId: string, profileId: string): number {
  const row = db
    .prepare(
      `
    SELECT COALESCE(MAX(sequence), 0) as sequence
    FROM sync_operations
    WHERE accountId = ? AND profileId = ?
  `,
    )
    .get(accountId, profileId) as { sequence: number };
  return row.sequence;
}

function getFirstRetainedSequence(accountId: string, profileId: string): number | null {
  const row = db
    .prepare(
      `
    SELECT MIN(sequence) as sequence
    FROM sync_operations
    WHERE accountId = ? AND profileId = ?
  `,
    )
    .get(accountId, profileId) as { sequence: number | null };
  return row.sequence ?? null;
}

function parsePayload(value: string | null): unknown {
  if (value == null) return null;
  try {
    return JSON.parse(value);
  } catch {
    return value;
  }
}

function parseNonNegativeInt(value: unknown, fallback: number): number {
  const parsed =
    typeof value === "number"
      ? value
      : typeof value === "string"
        ? Number.parseInt(value, 10)
        : NaN;
  return Number.isFinite(parsed) && parsed >= 0 ? parsed : fallback;
}

function asString(value: unknown): string | null {
  return typeof value === "string" && value.length > 0 ? value : null;
}

export default router;
