/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import { apiRouter } from "../apiRouter";
import type { Response } from "express";
import { compactDatabase, db, isTransientDatabaseError } from "../db";
import { newProfileRoutes, profileRoutes, syncLogRoutes, type ParamsRequest } from "../auth";
import type { SyncDeviceRow, SyncOperationRow } from "../db/types";
import { applySyncOperation, type ApplySyncOperationResult } from "../services/syncApplier";
import {
  dropHouseholdSourcesIfUnused,
  householdSourcesInUse,
  syncsHouseholdSources,
} from "../services/householdSources";
import { deleteRegistration } from "../services/privateProfiles";
import {
  getSyncGenerations,
  raiseSyncGeneration,
  type SyncGenerations,
} from "../services/syncGenerations";
import { HOUSEHOLD_SOURCE_SCOPE_ID } from "../sourceScope";
import { checkServerStart, currentServerStart } from "../serverStarts";
import { insertProfile, PUBLIC_PROFILE_COLUMNS } from "../services/profileCreation";
import { listEpisodeMarks } from "../services/episodeMarks";
import { pruneFieldEdits } from "../services/fieldEdits";
import {
  listContacts,
  listReceived,
  listRecommenders,
  listSent,
  listRecommendations,
  listShows,
  listSourceList,
  snapshotRow,
} from "../services/profileSnapshot";
import { combineTitleCopies, listMergedCopies } from "../services/titleCopies";
import { exchangeTitles, serverTitleHolder } from "../services/titleSync";
import { listProfileTitles, profilePosterUrls, withoutTitleFields } from "../titles";
import { cleanupCachedImage } from "../imageCache";
import { renameProfileOwner } from "../services/profileOwner";
import { takeProfileLocal } from "../services/profileTakeLocal";
import { findInvalidTimestampField, isEpochMs } from "../timestamps";
import { STALE_SOURCE_VERSION } from "../../src/lib/sourceVersions";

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

const router = apiRouter();
const profileRoute = profileRoutes(router);
const logRoute = syncLogRoutes(router);
const newProfileRoute = newProfileRoutes(router);

const MAX_PULL_LIMIT = 500;
const DEFAULT_PULL_LIMIT = 100;
const DEFAULT_SYNC_DEVICE_ACTIVE_DAYS = 30;
const CURSOR_GAP_ERROR = "changes since this device's last sync are gone; snapshot required";
const TIMESTAMP_FORMAT_ERROR =
  "timestamps must be epoch milliseconds; this app version is too old for the server";
const RESET_ERRORS: Record<keyof SyncGenerations, string> = {
  profile: "profile was reset on the server; reload required",
  householdSources: "household sources were reset on the server; reload required",
};
const NOT_SHARING_ERROR = "this profile doesn't use household sources";

// Each sync route works on one log. By default it is the profile's: its
// shows, recommendations, friends and own source list. With
// `?scope=household` it is the household source list's, which every
// profile using that list shares. Each
// log has its own sequence, deletion records, log floor and device
// registrations, keyed by its id: the profile's, or
// HOUSEHOLD_SOURCE_SCOPE_ID. The request still acts as its profile, and
// only a profile that uses the household list may sync it. A private
// profile may too, and nothing else; its use is kept per device, so every
// request for this log names its device.
interface SyncLog {
  id: string;
  household: boolean;
}

function readSyncLog(req: ParamsRequest, profileId: string): SyncLog | { error: string } {
  const scope = req.query.scope;
  if (scope === undefined) return { id: profileId, household: false };
  if (scope !== "household") return { error: 'scope must be "household" or left out.' };
  return { id: HOUSEHOLD_SOURCE_SCOPE_ID, household: true };
}

function sharesLog(profileId: string, log: SyncLog, deviceId: string | null): boolean {
  return !log.household || syncsHouseholdSources(profileId, deviceId);
}

function generationKey(log: SyncLog): keyof SyncGenerations {
  return log.household ? "householdSources" : "profile";
}

/**
 * The log the request names, or null once a refusal is sent: a bad scope,
 * or the household list for a profile that does not use it.
 */
function syncLogOrRefuse(
  req: ParamsRequest,
  res: Response,
  profileId: string,
  deviceId: string | null,
): SyncLog | null {
  const log = readSyncLog(req, profileId);
  if ("error" in log) {
    res.status(400).json({ error: log.error });
    return null;
  }
  if (!sharesLog(profileId, log, deviceId)) {
    res.status(409).json({ error: NOT_SHARING_ERROR, householdSourcesNotUsed: true });
    return null;
  }
  return log;
}

logRoute.post("/api/sync/devices", (req, res) => {
  const profileId = req.profileId;
  const deviceId = asString(req.body?.deviceId);
  const log = syncLogOrRefuse(req, res, profileId, deviceId);
  if (!log) return;
  if (!deviceId) return res.status(400).json({ error: "deviceId is required." });

  ensureDevice(log.id, deviceId, asString(req.body?.name));

  const device = getDevice(log.id, deviceId);
  return res.json({ success: true, device });
});

profileRoute.get("/api/sync/devices", (req, res) => {
  const devices = db
    .prepare(
      `
    SELECT *
    FROM sync_devices
    WHERE profileId = ?
    ORDER BY lastSeenAt DESC
  `,
    )
    .all(req.profileId) as SyncDeviceRow[];

  return res.json({ success: true, devices });
});

logRoute.patch("/api/sync/devices/:deviceId/cursor", (req, res) => {
  const profileId = req.profileId;
  const deviceId = req.params.deviceId;
  const log = syncLogOrRefuse(req, res, profileId, deviceId);
  if (!log) return;
  const cursor = parseNonNegativeInt(req.body?.cursor, -1);
  if (cursor < 0) return res.status(400).json({ error: "cursor must be a non-negative number." });

  ensureDevice(log.id, deviceId, asString(req.body?.deviceName));
  db.prepare(
    `
    UPDATE sync_devices
    SET lastPulledSequence = MAX(lastPulledSequence, ?),
        lastSeenAt = ?,
        updatedAt = ?
    WHERE profileId = ? AND deviceId = ?
  `,
  ).run(cursor, Date.now(), Date.now(), log.id, deviceId);
  const purgedOperations = purgeAcknowledgedSyncOperations(log.id);

  const device = getDevice(log.id, deviceId);
  return res.json({ success: true, device, purgedOperations });
});

// The profile's current sync generations, read before a device pushes or
// pulls so it can tell whether the server's data was replaced since its
// last sync, and this run of the server (server/serverStarts.ts).
//
// With `?scope=household` it is read for the household list's log, which is
// all a device with only private profiles syncs.
//
// The answer also says whether anything besides the asking profile uses the
// household list, since a device can't see the private profiles on others.
//
// It also notices a database file put back from an older copy (an SD card
// image, a copied database), which nothing in the file records. A device
// sends the log's generation, cursor and server run it last synced
// against, and with the generation unchanged either of these gives it away:
//
//   - the server no longer has that run, so it was put back from before it.
//     This catches any copy taken while the server was stopped.
//   - the cursor is past the end of the log, so the device has seen
//     changes the server no longer has. This catches a copy taken while the
//     server ran, until changes logged since the restore pass the cursor.
//
// Left alone, devices would ask for changes after a point the server has not
// reached and miss the new ones logged below it, and the changes the server
// lost would never be sent again. So the whole server is treated as
// restored: every profile's generation and the household list's are raised,
// and each device asks its user to reload or keep its copy, as after any
// restore. A device whose generation already differs is asked anyway, so it
// raises nothing, and one restore is noticed once.
logRoute.get("/api/sync/generations", (req, res) => {
  const profileId = req.profileId;
  const log = syncLogOrRefuse(req, res, profileId, asString(req.query.deviceId));
  if (!log) return;
  const knownGeneration = parseNonNegativeInt(req.query.generation, -1);
  if (
    knownGeneration >= 0 &&
    knownGeneration === getSyncGenerations(profileId)[generationKey(log)] &&
    restoredFromOlderCopy(log.id, req.query)
  ) {
    console.warn(
      `[sync] A device syncing profile ${profileId} has synced against data this server no longer ` +
        "has; the database looks put back from an older copy, so every profile is marked restored.",
    );
    markRestoredFromOlderCopy();
  }
  return res.json({
    success: true,
    generations: getSyncGenerations(profileId),
    serverStart: currentServerStart(),
    householdSourcesInUse: householdSourcesInUse(profileId, asString(req.query.deviceId) ?? ""),
  });
});

function restoredFromOlderCopy(logId: string, query: ParamsRequest["query"]): boolean {
  const startNumber = parseNonNegativeInt(query.startNumber, -1);
  const startId = typeof query.startId === "string" ? query.startId : "";
  if (
    startNumber > 0 &&
    startId &&
    checkServerStart({ number: startNumber, id: startId }) === "lost"
  ) {
    return true;
  }
  const cursor = parseNonNegativeInt(query.cursor, -1);
  return cursor > getLatestSequence(logId);
}

/** Raises every profile's generation and the household list's, at once. */
function markRestoredFromOlderCopy(): void {
  db.transaction(() => {
    const profiles = db.prepare("SELECT id FROM profiles").all() as Array<{
      id: string;
    }>;
    for (const { id } of profiles) raiseSyncGeneration(id);
    raiseSyncGeneration(HOUSEHOLD_SOURCE_SCOPE_ID);
  })();
}

logRoute.post("/api/sync/push", (req, res) => {
  const profileId = req.profileId;
  const log = readSyncLog(req, profileId);
  if ("error" in log) return res.status(400).json({ error: log.error });

  const operations = parseOperations(req.body?.operations);
  if (!operations) {
    return res.status(400).json({ error: "Expected body.operations to be an array." });
  }
  const pushingDeviceId = asString(req.body?.deviceId);

  // Changes to the household list from a profile that does not use it
  // are refused, and nothing is stored: the profile has left the list
  // they were made to.
  if (!sharesLog(profileId, log, pushingDeviceId)) {
    return res.json({
      ...refusedPush(operations, NOT_SHARING_ERROR),
      cursor: getLatestSequence(log.id),
      snapshotRequired: false,
      generations: getSyncGenerations(profileId),
    });
  }

  // A push carries the cursor its changes were made knowing. One older
  // than the purge point comes from a device that missed changes the
  // server no longer holds, so nothing is stored and the device asks its
  // user to reload or keep its copy. A push without a cursor is checked
  // against the device's acknowledged one, or 0 for a device the server
  // does not know.
  const claimedCursor = parseNonNegativeInt(req.body?.cursor, -1);
  const knownCursor =
    claimedCursor >= 0
      ? claimedCursor
      : pushingDeviceId
        ? (getDevice(log.id, pushingDeviceId)?.lastPulledSequence ?? 0)
        : 0;
  if (hasCursorGap(log.id, knownCursor)) {
    return res.json({
      ...refusedPush(operations, CURSOR_GAP_ERROR),
      cursor: getLatestSequence(log.id),
      snapshotRequired: true,
      generations: getSyncGenerations(profileId),
    });
  }

  // A device sends the generations it last synced against (see
  // server/services/syncGenerations.ts). If the log's differs, the device
  // holds data the server replaced, so its changes are refused and not
  // stored. A generation left out (a first sync, or an app from before
  // generations) is not checked.
  const generations = getSyncGenerations(profileId);
  const known = parseKnownGenerations(req.body?.generations);
  const scope = generationKey(log);
  const resetRequired = { profile: false, householdSources: false };
  resetRequired[scope] = differsFrom(known[scope], generations[scope]);

  let result: AppliedOperations;
  try {
    result = db.transaction(() => {
      if (pushingDeviceId) {
        ensureDevice(log.id, pushingDeviceId, asString(req.body?.deviceName));
      }
      return applyOperations(log, operations, resetRequired[scope]);
    })();
  } catch (error) {
    console.error("[sync] Failed to push sync operations:", error);
    return res.status(500).json({ error: "Failed to push sync operations." });
  }

  return res.json({
    success: true,
    ...result,
    cursor: getLatestSequence(log.id),
    snapshotRequired: false,
    generations,
    resetRequired,
  });
});

/** A push refused whole: every operation comes back with [error]. */
function refusedPush(operations: IncomingSyncOperation[], error: string) {
  return {
    success: true,
    accepted: 0,
    applied: 0,
    storedOnly: 0,
    skipped: operations.length,
    errors: operations.map((operation) => ({
      operationId: asString(operation.operationId),
      error,
    })),
  };
}

// The log's current rows, cursor and generations from one read, so a
// device joining the profile or the household list starts from a copy
// that matches the cursor exactly. The device registers when it
// acknowledges that cursor, after it has stored the copy: the server
// learns of it only once it holds the rows. The profile's sources are its
// own list, which it keeps while it uses the household list; the
// household list's snapshot is its sources alone.
logRoute.get("/api/sync/snapshot", (req, res) => {
  const profileId = req.profileId;
  const log = syncLogOrRefuse(req, res, profileId, asString(req.query.deviceId));
  if (!log) return;
  if (log.household) {
    const household = db.transaction(() => ({
      sources: listSourceList(log.id),
      cursor: getLatestSequence(log.id),
      generations: getSyncGenerations(profileId),
    }))();
    return res.json({ success: true, ...household });
  }
  const snapshot = db.transaction(() => ({
    shows: listShows(profileId).map(withoutTitleFields),
    sources: listSourceList(profileId),
    recommendations: listRecommendations(profileId).map(withoutTitleFields),
    contacts: listContacts(profileId),
    received: listReceived(profileId),
    sent: listSent(profileId),
    recommenders: listRecommenders(profileId),
    episodeMarks: listEpisodeMarks(profileId),
    mergedCopies: listMergedCopies(profileId),
    cursor: getLatestSequence(profileId),
    generations: getSyncGenerations(profileId),
  }))();
  return res.json({ success: true, ...snapshot });
});

// The titles behind those rows, which sync on their own
// (server/services/titleSync.ts).
profileRoute.get("/api/sync/titles", (req, res) => {
  return res.json({
    success: true,
    ...serverTitleHolder(),
    titles: listProfileTitles(req.profileId),
  });
});

profileRoute.post("/api/sync/titles", (req, res) => {
  return res.json({
    success: true,
    ...exchangeTitles(req.profileId, req.body?.send, req.body?.want),
  });
});

// A device adds a profile it made, with everything it holds for it, in
// one step: the profile, its queued changes and the device's record
// arrive together or not at all, so nobody sees a half-built profile and
// the device never syncs a profile the server does not know it holds.
// The device's cursor is set past its own changes, because it already
// has them.
//
// Repeating it is safe: a device whose response was lost sends the same
// request again, the profile is not created twice and its changes are
// skipped by operation id. A request for a profile id the server already
// has is treated as that repeat, but other devices may have changed the
// profile since, so the device's cursor stays where it was (0 for a
// device the server does not know) and its next sync pulls those
// changes. Moving it to the end would skip them, deletes included, which
// the device's snapshot pass does not bring.
//
// A profile that used the household source list as a private one goes on
// using it, with its own list kept beside it as for any profile. If the list
// is gone nothing is added (`householdSourcesGone`): the device first asks
// its user what to do with the copy it still has.
newProfileRoute.post("/api/sync/profiles", (req, res) => {
  const profileBody = req.body?.profile;
  const profileId =
    profileBody && typeof profileBody === "object" ? asString(profileBody.id) : null;
  if (!profileId || profileId !== req.profileId) {
    return res
      .status(400)
      .json({ error: "The profile's id must match the profile the request acts as." });
  }
  const operations = parseOperations(req.body?.operations);
  if (!operations) {
    return res.status(400).json({ error: "Expected body.operations to be an array." });
  }
  const deviceId = asString(req.body?.deviceId);
  if (!deviceId) return res.status(400).json({ error: "deviceId is required." });

  const generations = getSyncGenerations(profileId);
  // The profile is new to the server, so nothing of it can have been reset
  // since this device last synced with it, and its changes are to its own
  // lists, not the household's.
  const resetRequired = { profile: false, householdSources: false };

  let outcome:
    | { ok: true; result: AppliedOperations; cursor: number }
    | { ok: false; error: string; householdSourcesGone?: true };
  try {
    outcome = db.transaction(() => {
      const exists = db.prepare("SELECT id FROM profiles WHERE id = ?").get(profileId);
      if (!exists) {
        const usesHousehold = profileBody.useHouseholdSources === true;
        if (usesHousehold && !householdSourcesInUse()) {
          return {
            ok: false as const,
            error: "The household source list is gone from this server.",
            householdSourcesGone: true as const,
          };
        }
        const created = insertProfile(profileBody as Record<string, unknown>, {
          ownSources: true,
        });
        if (!created.ok) return created;
        if (usesHousehold) {
          const joinedAt = profileBody.householdJoinedAt;
          db.prepare(
            "UPDATE profiles SET useHouseholdSources = 1, householdJoinedAt = ? WHERE id = ?",
          ).run(isEpochMs(joinedAt) ? joinedAt : Date.now(), profileId);
        }
      }
      // A private profile turned household stops being registered by
      // identity; sends waiting to or from it stay, now a household
      // profile's.
      deleteRegistration(profileId);
      dropHouseholdSourcesIfUnused();
      ensureDevice(profileId, deviceId, asString(req.body?.deviceName));
      const result = applyOperations({ id: profileId, household: false }, operations, false);
      if (exists) {
        const cursor = getDevice(profileId, deviceId)?.lastPulledSequence ?? 0;
        return { ok: true as const, result, cursor };
      }
      const cursor = getLatestSequence(profileId);
      db.prepare(
        `
        UPDATE sync_devices SET lastPulledSequence = MAX(lastPulledSequence, ?)
        WHERE profileId = ? AND deviceId = ?
      `,
      ).run(cursor, profileId, deviceId);
      return { ok: true as const, result, cursor };
    })();
  } catch (error) {
    console.error("[sync] Failed to add a profile:", error);
    return res.status(500).json({ error: "Failed to add the profile." });
  }
  if (!outcome.ok) {
    const { error, householdSourcesGone } = outcome;
    return res.status(householdSourcesGone ? 409 : 400).json({ error, householdSourcesGone });
  }

  const profile = db
    .prepare(`SELECT ${PUBLIC_PROFILE_COLUMNS} FROM profiles WHERE id = ?`)
    .get(profileId);
  return res.json({
    success: true,
    profile,
    ...outcome.result,
    cursor: outcome.cursor,
    snapshotRequired: false,
    generations,
    resetRequired,
  });
});

/**
 * Takes the profile the request acts as local to the device that made it
 * (`deviceId` in the body): its data goes from the server, and it stays
 * registered by identity for household sends. See
 * server/services/profileTakeLocal.ts.
 */
profileRoute.post("/api/sync/take-local", (req, res) => {
  const profileId = req.profileId;
  const deviceId = asString(req.body?.deviceId);
  if (!deviceId) return res.status(400).json({ error: "deviceId is required." });
  const imagesToClean = profilePosterUrls(profileId);
  const result = takeProfileLocal(profileId, deviceId);
  if (!result.ok) return res.status(result.status).json({ error: result.error });
  compactDatabase();
  imagesToClean.forEach(cleanupCachedImage);
  res.json({ success: true, profile: result.profile });
});

logRoute.get("/api/sync/pull", (req, res) => {
  const profileId = req.profileId;
  const log = syncLogOrRefuse(req, res, profileId, asString(req.query.deviceId));
  if (!log) return;

  const since = parseNonNegativeInt(req.query.since, 0);
  const limit = Math.min(parseNonNegativeInt(req.query.limit, DEFAULT_PULL_LIMIT), MAX_PULL_LIMIT);
  const deviceId = typeof req.query.deviceId === "string" ? req.query.deviceId : "";
  const excludeDeviceId =
    typeof req.query.excludeDeviceId === "string" ? req.query.excludeDeviceId : deviceId;
  const device = deviceId ? getDevice(log.id, deviceId) : null;
  const deviceCursor = device?.lastPulledSequence ?? 0;
  const effectiveSince = Math.max(since, deviceCursor);
  const snapshotRequired = hasCursorGap(log.id, effectiveSince);

  const rows = db
    .prepare(
      `
    SELECT *
    FROM sync_operations
    WHERE profileId = ?
      AND sequence > ?
      AND (? = '' OR deviceId != ?)
    ORDER BY sequence ASC
    LIMIT ?
  `,
    )
    .all(log.id, effectiveSince, excludeDeviceId, excludeDeviceId, limit) as SyncOperationRow[];

  const operations = rows.map(rowToOperation);
  const latestSequence = getLatestSequence(log.id);
  const hasMore = rows.length === limit;
  const cursor = hasMore ? rows[rows.length - 1].sequence : latestSequence;

  if (deviceId) {
    ensureDevice(log.id, deviceId, null);
  }

  return res.json({
    success: true,
    cursor,
    latestSequence,
    hasMore,
    snapshotRequired,
    generations: getSyncGenerations(profileId),
    operations,
  });
});

interface SyncConflict {
  operationId: string;
  error: string;
  row: Record<string, unknown> | null;
}

interface AppliedOperations {
  accepted: number;
  applied: number;
  storedOnly: number;
  skipped: number;
  errors: Array<{ operationId: string | null; error: string }>;
  /**
   * Changes that collide with one made elsewhere (see isCollision), each
   * with the server's row as the snapshot carries it, or null when it is
   * gone.
   */
  conflicts: SyncConflict[];
  /**
   * Applied updates some of whose fields lost to newer edits made
   * elsewhere (newest edit wins, server/services/fieldEdits.ts). The rest
   * of each applied, so the device tells its user what was dropped.
   */
  partial: Array<{ operationId: string; fields: string[] }>;
}

/**
 * Stores and applies pushed operations in [log]. Call inside a
 * transaction. An operation already stored (a repeated push) is skipped;
 * every one is refused and not stored when [resetRequired]; one the
 * applier rejects is removed again so it is never broadcast.
 */
function applyOperations(
  log: SyncLog,
  operations: IncomingSyncOperation[],
  resetRequired: boolean,
): AppliedOperations {
  const insert = db.prepare(`
    INSERT OR IGNORE INTO sync_operations (
      operationId,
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
    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
  `);
  const counts: AppliedOperations = {
    accepted: 0,
    applied: 0,
    storedOnly: 0,
    skipped: 0,
    errors: [],
    conflicts: [],
    partial: [],
  };
  let secondCopyPossible = false;
  // What was refused of each row earlier in this push. Later changes to the
  // row may build on it, so they are refused with it: as collisions for the
  // user to decide together, or, where its create was refused by rule, for
  // that reason rather than as edits of a row deleted elsewhere.
  const collided = new Map<string, SyncConflict[]>();
  const refusedCreates = new Map<string, string>();

  for (const operation of operations) {
    const normalized = normalizeOperation(operation, log);
    if (!normalized.ok) {
      counts.errors.push({ operationId: normalized.operationId, error: normalized.error });
      continue;
    }
    ensureDevice(log.id, normalized.operation.deviceId, null);

    if (resetRequired) {
      counts.skipped++;
      counts.errors.push({
        operationId: normalized.operation.operationId,
        error: RESET_ERRORS[generationKey(log)],
      });
      continue;
    }

    const result = insert.run(
      normalized.operation.operationId,
      log.id,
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
      counts.skipped++;
      continue;
    }

    counts.accepted++;
    const { operationId, entityType, entityId, action } = normalized.operation;
    const rowKey = `${entityType}:${entityId}`;
    const earlier = collided.get(rowKey);
    // A create carries the whole row, so it is tried after changes refused
    // because the row was gone, and replaces them.
    const mayReplaceEarlier = action === "create" && earlier?.[0].row === null;
    const refusal =
      earlier && !mayReplaceEarlier
        ? earlier[0].error
        : action === "update"
          ? refusedCreates.get(rowKey)
          : undefined;
    const applyResult: ApplySyncOperationResult = refusal
      ? { status: "skipped", reason: refusal }
      : applyOrRefuse(normalized.operation, log.id);
    if (earlier && applyResult.status === "applied") {
      counts.conflicts = counts.conflicts.filter((conflict) => !earlier.includes(conflict));
      collided.delete(rowKey);
    }
    if (applyResult.status === "applied") {
      counts.applied++;
      if (applyResult.lostFields?.length) {
        counts.partial.push({
          operationId: normalized.operation.operationId,
          fields: applyResult.lostFields,
        });
      }
      secondCopyPossible ||= mayMakeSecondCopy(normalized.operation);
      // Devices that pull it must find it under the row it went to.
      if (applyResult.entityId) {
        db.prepare("UPDATE sync_operations SET entityId = ? WHERE operationId = ?").run(
          applyResult.entityId,
          normalized.operation.operationId,
        );
      }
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
    } else if (earlier || isCollision(applyResult.reason)) {
      const conflict: SyncConflict = {
        operationId,
        error: earlier?.[0].error ?? applyResult.reason ?? "sync operation collided",
        row: earlier ? earlier[0].row : entityId ? snapshotRow(log.id, entityType, entityId) : null,
      };
      counts.conflicts.push(conflict);
      collided.set(rowKey, [...(earlier ?? []), conflict]);
      db.prepare("DELETE FROM sync_operations WHERE operationId = ?").run(
        normalized.operation.operationId,
      );
    } else if (isKeptForOtherClients(applyResult.reason)) {
      counts.storedOnly++;
    } else {
      counts.skipped++;
      const error = applyResult.reason ?? "sync operation rejected";
      counts.errors.push({ operationId, error });
      if (action === "create") refusedCreates.set(rowKey, error);
      db.prepare("DELETE FROM sync_operations WHERE operationId = ?").run(
        normalized.operation.operationId,
      );
    }
  }
  // After the whole push, so edits that follow a create are on the copy
  // before it is combined.
  if (secondCopyPossible) combineTitleCopies(log.id);
  return counts;
}

// Applies one operation in a savepoint (a nested transaction), so one that
// throws is undone and refused on its own. Failing the push instead would
// have the device send the same changes on every sync, with none getting in.
//
// A refused change is dropped by its device, so a database failure of the
// database's own (a full disk, a locked file: isTransientDatabaseError) still
// fails the push: it says nothing about the change, which may well apply on
// the next sync.
function applyOrRefuse(
  operation: NormalizedSyncOperation,
  profileId: string,
): ApplySyncOperationResult {
  try {
    return db.transaction(() => applySyncOperation(operation, { profileId }))();
  } catch (error) {
    if (isTransientDatabaseError(error)) throw error;
    const { operationId, entityType, action } = operation;
    console.error(`[sync] Refused ${entityType} ${action} ${operationId}:`, error);
    return { status: "skipped", reason: "the server could not save this change" };
  }
}

/** Whether a change can leave the profile with two copies of a title. */
function mayMakeSecondCopy({ entityType, action, payload }: NormalizedSyncOperation): boolean {
  if (entityType !== "show" && entityType !== "recommendation") return false;
  return (
    action === "create" ||
    (action === "update" && !!payload && typeof payload === "object" && "tmdbId" in payload)
  );
}

// A change that collides with one made elsewhere which no rule settles: a
// stale version of a source's details, availability or links, an update
// to a row deleted since, or a delete of a row edited since. It is refused
// but not discarded: the device holds it, with the server's row, for its
// user to decide ("Pull, then push" in docs/architecture.md), and sends it again on each
// sync until then, so one whose collision has gone is taken. A stale
// progress edit is not one: the farther position wins, by rule, as the
// newest of other edits does.
const COLLISION_REASONS = new Set([
  ...Object.values(STALE_SOURCE_VERSION),
  "stale show update after delete",
  "stale source update after delete",
  "stale recommendation update after delete",
  "stale contact update after delete",
  "stale show delete",
  "stale source delete",
  "stale recommendation delete",
  "stale contact delete",
]);

function isCollision(reason: string | undefined): boolean {
  return typeof reason === "string" && COLLISION_REASONS.has(reason);
}

// An operation this server does not understand, of a kind it has no rule for
// or an update with no field it knows, may be from a newer client, so it is
// kept in the log for clients that do understand it. Every other refusal is
// removed and goes back to the device in `errors`.
function isKeptForOtherClients(reason: string | undefined): boolean {
  return (
    typeof reason === "string" &&
    (reason.startsWith("unsupported ") || reason.startsWith("no supported "))
  );
}

function ensureDevice(profileId: string, deviceId: string, name: string | null) {
  const now = Date.now();
  db.prepare(
    `
    INSERT INTO sync_devices (deviceId, profileId, name, createdAt, lastSeenAt, updatedAt)
    VALUES (?, ?, ?, ?, ?, ?)
    ON CONFLICT(deviceId, profileId) DO UPDATE SET
      name = COALESCE(excluded.name, sync_devices.name),
      lastSeenAt = excluded.lastSeenAt,
      updatedAt = excluded.updatedAt
  `,
  ).run(deviceId, profileId, name, now, now, now);
  if (name) renameProfileOwner(deviceId, name);
}

function getDevice(profileId: string, deviceId: string): SyncDeviceRow | null {
  return (
    (db
      .prepare(
        `
    SELECT *
    FROM sync_devices
    WHERE profileId = ? AND deviceId = ?
  `,
      )
      .get(profileId, deviceId) as SyncDeviceRow | undefined) ?? null
  );
}

// Purges a log (a profile's or the household list's, keyed by [profileId])
// up to the oldest cursor among its devices, after forgetting devices away
// longer than the active-device window so they stop holding it back. A
// forgotten device that returns has a cursor older than the purge point,
// which the gap rule catches, so its record is not needed.
//
// Field edit times of rows deleted since go too.
//
// Tombstones go with the log: one whose delete was purged protects
// nothing, because any device that could still send a stale change to
// that row has a cursor before the purge point. One that says which copy a
// row was combined into stays while that copy does, because the web's offline
// queue has no cursor and may name the old copy at any time.
function purgeAcknowledgedSyncOperations(profileId: string): number {
  return db.transaction(() => {
    db.prepare("DELETE FROM sync_devices WHERE profileId = ? AND lastSeenAt < ?").run(
      profileId,
      Date.now() - syncDeviceActiveMs(),
    );
    const { floor } = db
      .prepare(
        `
      SELECT MIN(lastPulledSequence) AS floor
      FROM sync_devices
      WHERE profileId = ?
    `,
      )
      .get(profileId) as { floor: number | null };
    if (floor === null) return 0;

    const purged = db
      .prepare("DELETE FROM sync_operations WHERE profileId = ? AND sequence <= ?")
      .run(profileId, floor).changes;
    db.prepare(
      `
      INSERT INTO sync_log_floors (profileId, purgedThroughSequence, updatedAt)
      VALUES (?, ?, ?)
      ON CONFLICT(profileId) DO UPDATE SET
        purgedThroughSequence = MAX(sync_log_floors.purgedThroughSequence, excluded.purgedThroughSequence),
        updatedAt = excluded.updatedAt
    `,
    ).run(profileId, floor, Date.now());
    db.prepare(
      `
      DELETE FROM sync_tombstones
      WHERE profileId = ?
        AND (
          operationId IS NULL
          OR operationId NOT IN (
            SELECT operationId FROM sync_operations WHERE profileId = ?
          )
        )
        AND NOT (
          mergedInto IS NOT NULL
          AND (
            (entityType = 'show' AND mergedInto IN (SELECT id FROM shows))
            OR (entityType = 'recommendation' AND mergedInto IN (SELECT id FROM recommendations))
          )
        )
    `,
    ).run(profileId, profileId);
    pruneFieldEdits(profileId);
    return purged;
  })();
}

// The sequence the profile's log has been purged through; 0 if never.
function getPurgedThrough(profileId: string): number {
  const row = db
    .prepare("SELECT purgedThroughSequence FROM sync_log_floors WHERE profileId = ?")
    .get(profileId) as { purgedThroughSequence: number } | undefined;
  return row?.purgedThroughSequence ?? 0;
}

// The gap rule: a device whose cursor is older than the purge point
// missed changes the server no longer holds, so it cannot catch up or
// have its changes compared, and must reload or keep its copy. How long
// it was away does not matter.
function hasCursorGap(profileId: string, cursor: number): boolean {
  return cursor < getPurgedThrough(profileId);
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
  log: SyncLog,
):
  | { ok: true; operation: NormalizedSyncOperation }
  | { ok: false; operationId: string | null; error: string } {
  const operationId = asString(operation.operationId);
  if (!operationId) return { ok: false, operationId: null, error: "operationId is required." };

  const profileId = asString(operation.profileId);
  if (!profileId) return { ok: false, operationId, error: "profileId is required." };
  if (profileId !== log.id) {
    return {
      ok: false,
      operationId,
      error: log.household
        ? "operation profileId does not match the household source list."
        : "operation profileId does not match active profile.",
    };
  }

  const deviceId = asString(operation.deviceId);
  if (!deviceId) return { ok: false, operationId, error: "deviceId is required." };

  const entityType = asString(operation.entityType);
  if (!entityType) return { ok: false, operationId, error: "entityType is required." };
  if (log.household && entityType !== "source") {
    return {
      ok: false,
      operationId,
      error: "only source changes belong to the household source list.",
    };
  }

  const action = asString(operation.action);
  if (!action) return { ok: false, operationId, error: "action is required." };

  // Timestamps are epoch milliseconds end to end. A client still
  // sending ISO text (an older app) is refused here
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

function getLatestSequence(profileId: string): number {
  const row = db
    .prepare(
      `
    SELECT COALESCE(MAX(sequence), 0) as sequence
    FROM sync_operations
    WHERE profileId = ?
  `,
    )
    .get(profileId) as { sequence: number };
  // Purging usually empties the log; the cursor must not fall back to 0.
  return Math.max(row.sequence, getPurgedThrough(profileId));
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
