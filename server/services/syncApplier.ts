/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import { db } from "../db";
import {
  isStaleShowProgressEdit,
  isStaleWatchLater,
  STALE_SHOW_PROGRESS,
  STALE_WATCH_LATER,
  watchedBeatsWatchLater,
} from "../showProgress";
import { isValidRating } from "../../src/lib/showRating";
import { readMediaType } from "../../src/lib/titleIdentity";
import { startedAtAfter, startedAtOfEdit } from "../../src/lib/showStatus";
import type { SourceRow } from "../db/types";
import { normalizeSourceLinks, validateSourceLinks } from "../sourceRelations";
import { getSourceScopeId } from "../sourceScope";
import { readPictureFields } from "./profileCreation";
import {
  hasMarkedShow,
  readEpisodeMarkEdits,
  recordEpisodeMarks,
  storeEpisodeMark,
} from "./episodeMarks";
import { insertRecommender } from "./recommenders";
import { episodeMarkId, readEpisodeMark, specialsWatched } from "../../src/lib/episodeMarks";
import { isRecommenderParentKind } from "../../src/lib/recommenders";
import { clearSyncTombstone, isStaleAgainstTombstone, recordSyncTombstone } from "./syncTombstones";
import {
  clearFieldEdits,
  fieldEditTimes,
  lostFields,
  newerFields,
  recordFieldEdits,
} from "./fieldEdits";
import {
  buildUpdateClause,
  CONTACT_UPDATABLE_COLUMNS,
  PROFILE_UPDATABLE_COLUMNS,
  RECOMMENDATION_UPDATABLE_COLUMNS,
  SHOW_UPDATABLE_COLUMNS,
  SOURCE_UPDATABLE_COLUMNS,
} from "../updateClause";

export interface ApplySyncOperationInput {
  operationId: string;
  profileId: string;
  deviceId: string;
  entityType: string;
  entityId: string | null;
  action: string;
  payload: unknown;
  createdAt: number;
}

export interface ApplySyncOperationContext {
  accountId: string;
  profileId: string;
}

export interface ApplySyncOperationResult {
  status: "applied" | "skipped";
  reason?: string;
  canonicalPayload?: Record<string, unknown>;
  /** Fields of an applied update that lost to newer edits made elsewhere. */
  lostFields?: string[];
}

export function applySyncOperation(
  operation: ApplySyncOperationInput,
  context: ApplySyncOperationContext,
): ApplySyncOperationResult {
  if (operation.profileId !== context.profileId) {
    return { status: "skipped", reason: "profile mismatch" };
  }

  switch (operation.entityType) {
    case "show":
      return applyShowOperation(operation, context);
    case "source":
      return applySourceOperation(operation, context);
    case "recommendation":
      return applyRecommendationOperation(operation, context);
    case "contact":
      return applyContactOperation(operation, context);
    case "received":
      return applyReceivedOperation(operation, context);
    case "sent":
      return applySentOperation(operation, context);
    case "recommender":
      return applyRecommenderOperation(operation, context);
    case "episode_mark":
      return applyEpisodeMarkOperation(operation, context);
    case "profile":
      return applyProfileOperation(operation, context);
    default:
      return { status: "skipped", reason: `unsupported entityType ${operation.entityType}` };
  }
}

function applyShowOperation(
  operation: ApplySyncOperationInput,
  context: ApplySyncOperationContext,
): ApplySyncOperationResult {
  const payload = objectPayload(operation.payload);
  const id = stableEntityId(operation, payload);
  if (!id) return { status: "skipped", reason: "missing show id" };
  const existingUpdatedAt = getExistingTimestamp("shows", id, context.profileId, "updatedAt");
  const incomingUpdatedAt = incomingTimestamp(payload, operation.createdAt, "updatedAt");
  const existingShow = getShowRow(id, context.profileId);

  if (operation.action === "delete") {
    if (!shouldApplyIncomingChange(existingUpdatedAt, operation.createdAt)) {
      return { status: "skipped", reason: "stale show delete" };
    }
    db.prepare("DELETE FROM shows WHERE id = ? AND profileId = ?").run(id, context.profileId);
    recordDeleteTombstone(operation, context, id, context.profileId);
    return { status: "applied" };
  }

  // Refused rather than stored, so no device holds a rating the dialog
  // cannot show (src/lib/showRating.ts).
  if (payload && Object.hasOwn(payload, "rating") && !isValidRating(payload.rating)) {
    return { status: "skipped", reason: "invalid show rating" };
  }

  if (operation.action === "update") {
    if (!payload) return { status: "skipped", reason: "missing show update payload" };
    const updates = normalizeShowUpdatePayload(payload);
    // `marks` are edits of the show's marks that go with the change, as in
    // the web's PATCH (server/routes/shows.ts): a position refused as stale
    // below takes them with it.
    const marks = readEpisodeMarkEdits(id, payload.marks);
    if (!marks) return { status: "skipped", reason: "invalid show episode marks" };
    // Not a position, so it moves nothing (src/lib/episodeMarks.ts).
    const specials = specialsWatched(
      updates.currentSeason,
      updates.currentEpisode,
      incomingUpdatedAt,
    );
    if (specials) {
      delete updates.currentSeason;
      delete updates.currentEpisode;
      marks.push(...specials);
    }
    if (marks.some((mark) => mark.state === "watched") && updates.lastWatchedAt === undefined) {
      updates.lastWatchedAt = operation.createdAt;
    }
    const changesProgress = hasAnyKey(updates, ["currentSeason", "currentEpisode"]);
    const baseVersions = readBaseVersions(payload);

    if (operationIsStaleAgainstTombstone(operation, context, id, context.profileId)) {
      return { status: "skipped", reason: "stale show update after delete" };
    }
    if (
      changesProgress &&
      existingShow &&
      isStaleShowProgressEdit(updates, baseVersions.progress, existingShow)
    ) {
      return { status: "skipped", reason: STALE_SHOW_PROGRESS };
    }
    if (existingShow && isStaleWatchLater(updates, baseVersions.progress ?? null, existingShow)) {
      return { status: "skipped", reason: STALE_WATCH_LATER };
    }
    // Each mark is judged on its own, newest edit winning, so one losing to
    // a newer edit made elsewhere leaves the rest, and the device takes the
    // newer one when it pulls.
    if (marks.length > 0 && existingShow) {
      recordEpisodeMarks(context.accountId, context.profileId, id, marks);
    }
    // Merged earliest first, apart from the newest-edit rule below
    // (src/lib/showStatus.ts).
    const incomingStartedAt = updates.startedAt;
    delete updates.startedAt;
    // A versioned progress edit was judged above, with the watch time it
    // brings; every other field goes to the newest edit of that field.
    const kept = newerFields(
      updates,
      fieldEditTimes(context.profileId, "show", id),
      incomingUpdatedAt,
      changesProgress && baseVersions.progress != null ? VERSIONED_PROGRESS_FIELDS : undefined,
    );
    if (
      hasAnyKey(kept, ["currentSeason", "currentEpisode"]) &&
      watchedBeatsWatchLater(updates, existingShow)
    ) {
      kept.status = "watching";
    }
    // Marks alone leave it, as they leave the rest of the show.
    if (existingShow && (Object.keys(kept).length > 0 || incomingStartedAt !== undefined)) {
      const startedAt = startedAtOfEdit(
        existingShow,
        {
          status: kept.status as string | null | undefined,
          isArchived: kept.isArchived as number | undefined,
          startedAt: incomingStartedAt as number | undefined,
        },
        operation.createdAt,
      );
      if (startedAt !== existingShow.startedAt) kept.startedAt = startedAt;
    }
    if (Object.keys(kept).length === 0) {
      return marks.length > 0 && existingShow
        ? { status: "applied", canonicalPayload: showPayload(id, context.profileId) }
        : { status: "skipped", reason: "stale show update" };
    }
    const lost = lostFields(updates, kept);
    const keptProgress = hasAnyKey(kept, ["currentSeason", "currentEpisode"]);
    // An undo sends its own, which may be null, as in the web's PATCH.
    if ((keptProgress || kept.isArchived === 1) && kept.lastWatchedAt === undefined) {
      kept.lastWatchedAt = operation.createdAt;
    }
    if (keptProgress) {
      kept.progressVersion = (existingShow?.progressVersion ?? 0) + 1;
    }
    const built = buildUpdateClause(SHOW_UPDATABLE_COLUMNS, kept);
    if (!built) return { status: "skipped", reason: "no supported show updates" };
    applyNewerUpdate("shows", built, incomingUpdatedAt, id, context.profileId);
    recordFieldEdits(
      context.profileId,
      "show",
      id,
      Object.keys(kept).filter((field) => field !== "progressVersion" && field !== "startedAt"),
      incomingUpdatedAt,
    );
    return {
      status: "applied",
      canonicalPayload: showPayload(id, context.profileId),
      lostFields: lost,
    };
  }

  if (operation.action === "create") {
    if (!payload || typeof payload.title !== "string") {
      return { status: "skipped", reason: "missing show create payload" };
    }
    const mediaType = readMediaType(payload.mediaType);
    if (!mediaType) return { status: "skipped", reason: "invalid show media type" };
    if (operationIsStaleAgainstTombstone(operation, context, id, context.profileId)) {
      return { status: "skipped", reason: "stale show create after delete" };
    }
    const show = normalizeShowPayload(payload);
    const specials = specialsWatched(show.currentSeason, show.currentEpisode, incomingUpdatedAt);
    if (specials) Object.assign(show, { currentSeason: 1, currentEpisode: 0 });
    show.startedAt = startedAtAfter(
      {
        startedAt: nullableNumber(show.startedAt),
        status: nullableString(show.status),
        isArchived: nullableNumber(show.isArchived),
        mediaType,
      },
      operation.createdAt,
    );
    const inserted = db
      .prepare(
        `
      INSERT OR IGNORE INTO shows (
        id, userId, profileId, title, service, mediaType, tmdbId, currentSeason, currentEpisode,
        progressVersion, status, posterUrl, nextEpisodeReleaseDate, lastAiredDate, totalSeasons,
        totalEpisodes, tmdbData, isArchived, lastAcknowledgedEpisode, rating,
        suggestToOthers, comments, lastWatchedAt, createdAt, updatedAt, startedAt
      )
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    `,
      )
      .run(
        id,
        context.accountId,
        context.profileId,
        show.title,
        nullableString(show.service),
        mediaType,
        nullableNumber(show.tmdbId),
        nullableNumber(show.currentSeason) ?? 1,
        nullableNumber(show.currentEpisode) ?? 0,
        nullableNumber(show.progressVersion) ?? 1,
        nullableString(show.status) ?? "watching",
        nullableString(show.posterUrl),
        nullableString(show.nextEpisodeReleaseDate),
        nullableString(show.lastAiredDate),
        nullableNumber(show.totalSeasons),
        nullableNumber(show.totalEpisodes),
        normalizeJsonText(show.tmdbData),
        booleanToSqliteInteger(show.isArchived) ?? nullableNumber(show.isArchived) ?? 0,
        nullableString(show.lastAcknowledgedEpisode),
        nullableNumber(show.rating),
        flagToSqliteInteger(show.suggestToOthers),
        nullableString(show.comments),
        nullableNumber(show.lastWatchedAt),
        operation.createdAt,
        incomingUpdatedAt,
        show.startedAt,
      );
    clearOperationTombstone(operation, context, id, context.profileId);
    if (specials && inserted.changes > 0) {
      recordEpisodeMarks(context.accountId, context.profileId, id, specials);
    }
    return { status: "applied", canonicalPayload: showPayload(id, context.profileId) };
  }

  return { status: "skipped", reason: `unsupported show action ${operation.action}` };
}

function applySourceOperation(
  operation: ApplySyncOperationInput,
  context: ApplySyncOperationContext,
): ApplySyncOperationResult {
  const payload = objectPayload(operation.payload);
  const id = stableEntityId(operation, payload);
  const scopeId = getSourceScopeId(context.accountId, context.profileId);
  if (!id) return { status: "skipped", reason: "missing source id" };
  const existingUpdatedAt = getExistingTimestamp("sources", id, scopeId, "updatedAt");
  const incomingUpdatedAt = incomingTimestamp(payload, operation.createdAt, "updatedAt");
  const existingSource = getSourceRow(id, scopeId);

  if (operation.action === "delete") {
    if (!shouldApplyIncomingChange(existingUpdatedAt, operation.createdAt)) {
      return { status: "skipped", reason: "stale source delete" };
    }
    db.prepare(
      "UPDATE sources SET aliasForSourceId = NULL, updatedAt = ? WHERE profileId = ? AND aliasForSourceId = ?",
    ).run(Date.now(), scopeId, id);
    db.prepare(
      "UPDATE sources SET providedBySourceId = NULL, updatedAt = ? WHERE profileId = ? AND providedBySourceId = ?",
    ).run(Date.now(), scopeId, id);
    db.prepare("DELETE FROM sources WHERE id = ? AND profileId = ?").run(id, scopeId);
    recordDeleteTombstone(operation, context, id, scopeId);
    return { status: "applied" };
  }

  if (operation.action === "update") {
    if (!payload) return { status: "skipped", reason: "missing source update payload" };
    const updates = normalizeSourceLinks(normalizeSourceUpdatePayload(payload));
    const baseVersions = readBaseVersions(payload);
    const changesAvailability = hasAnyKey(updates, ["isActive", "suspendedAt"]);
    const changesDetails = hasAnyKey(updates, ["name", "type", "networkName"]);
    const changesRelationships = hasAnyKey(updates, ["aliasForSourceId", "providedBySourceId"]);

    if (operationIsStaleAgainstTombstone(operation, context, id, scopeId)) {
      return { status: "skipped", reason: "stale source update after delete" };
    }
    if (
      sourceConcernIsStale(
        changesAvailability,
        baseVersions.availability,
        existingSource?.availabilityVersion,
      )
    ) {
      return { status: "skipped", reason: "stale source availability version" };
    }
    if (
      sourceConcernIsStale(changesDetails, baseVersions.details, existingSource?.detailsVersion)
    ) {
      return { status: "skipped", reason: "stale source details version" };
    }
    if (
      sourceConcernIsStale(
        changesRelationships,
        baseVersions.relationships,
        existingSource?.relationshipVersion,
      )
    ) {
      return { status: "skipped", reason: "stale source relationship version" };
    }
    if (
      sourceHasUnversionedConcernChange({
        changesAvailability,
        changesDetails,
        changesRelationships,
        baseVersions,
      }) &&
      !shouldApplyIncomingChange(existingUpdatedAt, incomingUpdatedAt)
    ) {
      return { status: "skipped", reason: "stale source update" };
    }
    if (typeof updates.name === "string" && sourceNameExists(scopeId, updates.name, id)) {
      return { status: "skipped", reason: "duplicate source name" };
    }
    if (changesRelationships) {
      const validationError = validateSourceLinks(id, getSourceRows(scopeId), updates);
      if (validationError) {
        return { status: "skipped", reason: `invalid source relationship: ${validationError}` };
      }
    }

    if (changesAvailability) {
      updates.availabilityVersion = (existingSource?.availabilityVersion ?? 0) + 1;
    }
    if (changesDetails) {
      updates.detailsVersion = (existingSource?.detailsVersion ?? 0) + 1;
    }
    if (changesRelationships) {
      updates.relationshipVersion = (existingSource?.relationshipVersion ?? 0) + 1;
    }

    const built = buildUpdateClause(SOURCE_UPDATABLE_COLUMNS, updates);
    if (!built) return { status: "skipped", reason: "no supported source updates" };
    db.prepare(
      `UPDATE sources SET ${built.setClause}, updatedAt = ? WHERE id = ? AND profileId = ?`,
    ).run(...built.values, incomingUpdatedAt, id, scopeId);
    return { status: "applied", canonicalPayload: sourcePayload(id, scopeId) };
  }

  if (operation.action === "create") {
    if (!payload || typeof payload.name !== "string" || typeof payload.type !== "string") {
      return { status: "skipped", reason: "missing source create payload" };
    }
    if (operationIsStaleAgainstTombstone(operation, context, id, scopeId)) {
      return { status: "skipped", reason: "stale source create after delete" };
    }
    const sourceType = normalizeSourceType(payload.type);
    const isActive = normalizeSourceActive(payload.isActive);
    const trimmedName = payload.name.trim();
    if (!trimmedName) {
      return { status: "skipped", reason: "missing source create payload" };
    }
    if (sourceNameExists(scopeId, trimmedName, id)) {
      return { status: "skipped", reason: "duplicate source name" };
    }
    const normalizedLinks = normalizeSourceLinks({
      aliasForSourceId: nullableString(payload.aliasForSourceId),
      providedBySourceId: nullableString(payload.providedBySourceId),
    });
    const validationError = validateSourceLinks(
      id,
      [
        ...getSourceRows(scopeId),
        {
          id,
          userId: context.accountId,
          profileId: scopeId,
          name: trimmedName,
          type: sourceType,
          isActive,
          networkName: nullableString(payload.networkName),
          aliasForSourceId: normalizedLinks.aliasForSourceId ?? null,
          providedBySourceId: normalizedLinks.aliasForSourceId
            ? null
            : (normalizedLinks.providedBySourceId ?? null),
          suspendedAt: nullableNumber(payload.suspendedAt),
          detailsVersion: nullableNumber(payload.detailsVersion) ?? 1,
          availabilityVersion: nullableNumber(payload.availabilityVersion) ?? 1,
          relationshipVersion: nullableNumber(payload.relationshipVersion) ?? 1,
          updatedAt: incomingUpdatedAt,
        },
      ],
      normalizedLinks,
    );
    if (validationError) {
      return { status: "skipped", reason: `invalid source relationship: ${validationError}` };
    }
    db.prepare(
      `
      INSERT OR IGNORE INTO sources (
        id, userId, profileId, name, type, isActive, networkName,
        aliasForSourceId, providedBySourceId, suspendedAt,
        detailsVersion, availabilityVersion, relationshipVersion, updatedAt
      )
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    `,
    ).run(
      id,
      context.accountId,
      scopeId,
      trimmedName,
      sourceType,
      isActive,
      nullableString(payload.networkName),
      normalizedLinks.aliasForSourceId,
      normalizedLinks.aliasForSourceId ? null : normalizedLinks.providedBySourceId,
      nullableNumber(payload.suspendedAt),
      nullableNumber(payload.detailsVersion) ?? 1,
      nullableNumber(payload.availabilityVersion) ?? 1,
      nullableNumber(payload.relationshipVersion) ?? 1,
      incomingUpdatedAt,
    );
    clearOperationTombstone(operation, context, id, scopeId);
    return { status: "applied", canonicalPayload: sourcePayload(id, scopeId) };
  }

  return { status: "skipped", reason: `unsupported source action ${operation.action}` };
}

function applyRecommendationOperation(
  operation: ApplySyncOperationInput,
  context: ApplySyncOperationContext,
): ApplySyncOperationResult {
  const payload = objectPayload(operation.payload);
  const id = stableEntityId(operation, payload);
  if (!id) return { status: "skipped", reason: "missing recommendation id" };
  const existingUpdatedAt = getExistingTimestamp(
    "recommendations",
    id,
    context.profileId,
    "updatedAt",
  );
  const incomingUpdatedAt = incomingTimestamp(payload, operation.createdAt, "updatedAt");

  if (operation.action === "delete") {
    if (!shouldApplyIncomingChange(existingUpdatedAt, operation.createdAt)) {
      return { status: "skipped", reason: "stale recommendation delete" };
    }
    db.prepare("DELETE FROM recommendations WHERE id = ? AND profileId = ?").run(
      id,
      context.profileId,
    );
    recordDeleteTombstone(operation, context, id, context.profileId);
    return { status: "applied" };
  }

  if (operation.action === "create") {
    if (!payload || typeof payload.title !== "string") {
      return { status: "skipped", reason: "missing recommendation create payload" };
    }
    const mediaType = readMediaType(payload.mediaType);
    if (!mediaType) return { status: "skipped", reason: "invalid recommendation media type" };
    if (operationIsStaleAgainstTombstone(operation, context, id, context.profileId)) {
      return { status: "skipped", reason: "stale recommendation create after delete" };
    }
    db.prepare(
      `
      INSERT OR IGNORE INTO recommendations (
        id, userId, profileId, title, notes, service, mediaType, tmdbId, posterUrl, tmdbData, createdAt, updatedAt
      )
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    `,
    ).run(
      id,
      context.accountId,
      context.profileId,
      payload.title,
      nullableString(payload.notes),
      nullableString(payload.service),
      mediaType,
      nullableNumber(payload.tmdbId),
      nullableString(payload.posterUrl),
      normalizeJsonText(payload.tmdbData),
      operation.createdAt,
      incomingUpdatedAt,
    );
    clearOperationTombstone(operation, context, id, context.profileId);
    return { status: "applied" };
  }

  if (operation.action === "update") {
    // An update carries only the fields it changes; a title it sends must
    // be text.
    if (!payload || (Object.hasOwn(payload, "title") && typeof payload.title !== "string")) {
      return { status: "skipped", reason: "missing recommendation update payload" };
    }
    if (operationIsStaleAgainstTombstone(operation, context, id, context.profileId)) {
      return { status: "skipped", reason: "stale recommendation update after delete" };
    }
    const updates = pickColumns(
      typeof payload.title === "string" ? { ...payload, title: payload.title.trim() } : payload,
      RECOMMENDATION_UPDATABLE_COLUMNS,
    );
    if (Object.keys(updates).length === 0) {
      return { status: "skipped", reason: "no supported recommendation updates" };
    }
    const kept = newerFields(
      updates,
      fieldEditTimes(context.profileId, "recommendation", id),
      incomingUpdatedAt,
    );
    const built = buildUpdateClause(RECOMMENDATION_UPDATABLE_COLUMNS, kept);
    if (!built) return { status: "skipped", reason: "stale recommendation update" };
    applyNewerUpdate("recommendations", built, incomingUpdatedAt, id, context.profileId);
    recordFieldEdits(context.profileId, "recommendation", id, Object.keys(kept), incomingUpdatedAt);
    return { status: "applied", lostFields: lostFields(updates, kept) };
  }

  return { status: "skipped", reason: `unsupported recommendation action ${operation.action}` };
}

/**
 * The received record ("this friend sent me this show") is only ever
 * created: an import adds rows and nothing edits or removes them, so a
 * replayed create is ignored by id.
 */
function applyReceivedOperation(
  operation: ApplySyncOperationInput,
  context: ApplySyncOperationContext,
): ApplySyncOperationResult {
  if (operation.action !== "create") {
    return { status: "skipped", reason: `unsupported received action ${operation.action}` };
  }
  const payload = objectPayload(operation.payload);
  const id = stableEntityId(operation, payload);
  if (!id) return { status: "skipped", reason: "missing received id" };
  const contactId = nullableString(payload?.contactId);
  const friendProfileId = nullableString(payload?.friendProfileId);
  if (!payload || !contactId || !friendProfileId) {
    return { status: "skipped", reason: "missing received create payload" };
  }
  const mediaType = readMediaType(payload.mediaType);
  if (!mediaType) return { status: "skipped", reason: "invalid received media type" };
  db.prepare(
    `
    INSERT OR IGNORE INTO received_recommendations (
      id, userId, profileId, mediaType, tmdbId, contactId, receivedAt, friendProfileId, title
    )
    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
  `,
  ).run(
    id,
    context.accountId,
    context.profileId,
    mediaType,
    nullableNumber(payload.tmdbId),
    contactId,
    nullableNumber(payload.receivedAt) ?? operation.createdAt,
    friendProfileId,
    nullableString(payload.title),
  );
  return { status: "applied" };
}

/**
 * The sent record ("I sent this friend this show") is only ever created,
 * like the received record, so a replayed create is ignored by id.
 */
function applySentOperation(
  operation: ApplySyncOperationInput,
  context: ApplySyncOperationContext,
): ApplySyncOperationResult {
  if (operation.action !== "create") {
    return { status: "skipped", reason: `unsupported sent action ${operation.action}` };
  }
  const payload = objectPayload(operation.payload);
  const id = stableEntityId(operation, payload);
  if (!id) return { status: "skipped", reason: "missing sent id" };
  const friendProfileId = nullableString(payload?.friendProfileId);
  const title = nullableString(payload?.title);
  if (!payload || !friendProfileId || !title) {
    return { status: "skipped", reason: "missing sent create payload" };
  }
  const mediaType = readMediaType(payload.mediaType);
  if (!mediaType) return { status: "skipped", reason: "invalid sent media type" };
  db.prepare(
    `
    INSERT OR IGNORE INTO sent_recommendations (
      id, userId, profileId, friendProfileId, mediaType, tmdbId, title, sentAt
    )
    VALUES (?, ?, ?, ?, ?, ?, ?, ?)
  `,
  ).run(
    id,
    context.accountId,
    context.profileId,
    friendProfileId,
    mediaType,
    nullableNumber(payload.tmdbId),
    title,
    nullableNumber(payload.sentAt) ?? operation.createdAt,
  );
  return { status: "applied" };
}

/**
 * A recommender row is only created or deleted (src/lib/recommenders.ts).
 * Its id is derived from what it says, so two devices adding the same
 * person make the same row, and the second create is ignored by id.
 */
function applyRecommenderOperation(
  operation: ApplySyncOperationInput,
  context: ApplySyncOperationContext,
): ApplySyncOperationResult {
  const payload = objectPayload(operation.payload);
  const id = stableEntityId(operation, payload);
  if (!id) return { status: "skipped", reason: "missing recommender id" };

  if (operation.action === "delete") {
    const existing = db
      .prepare("SELECT createdAt FROM recommenders WHERE id = ? AND profileId = ?")
      .get(id, context.profileId) as { createdAt: number } | undefined;
    // Added again since the delete was made.
    if (existing && existing.createdAt > operation.createdAt) {
      return { status: "skipped", reason: "stale recommender delete" };
    }
    db.prepare("DELETE FROM recommenders WHERE id = ? AND profileId = ?").run(
      id,
      context.profileId,
    );
    recordDeleteTombstone(operation, context, id, context.profileId);
    return { status: "applied" };
  }

  if (operation.action !== "create") {
    return { status: "skipped", reason: `unsupported recommender action ${operation.action}` };
  }
  const parentKind = payload?.parentKind;
  const parentId = nullableString(payload?.parentId);
  const name = nullableString(payload?.name);
  if (!payload || !isRecommenderParentKind(parentKind) || !parentId || !name?.trim()) {
    return { status: "skipped", reason: "missing recommender create payload" };
  }
  if (operationIsStaleAgainstTombstone(operation, context, id, context.profileId)) {
    return { status: "skipped", reason: "stale recommender create after delete" };
  }
  // Refused rather than stored without a parent, which nothing would
  // clean up: the parent was deleted elsewhere, and devices delete its
  // rows with it.
  const parentTable = parentKind === "show" ? "shows" : "recommendations";
  if (
    !db
      .prepare(`SELECT 1 FROM ${parentTable} WHERE id = ? AND profileId = ?`)
      .get(parentId, context.profileId)
  ) {
    return { status: "skipped", reason: "stale recommender create after its parent's delete" };
  }
  const result = insertRecommender({
    accountId: context.accountId,
    profileId: context.profileId,
    parentKind,
    parentId,
    contactId: nullableString(payload.contactId),
    name,
    createdAt: nullableNumber(payload.createdAt) ?? operation.createdAt,
    id,
  });
  if (!result) return { status: "skipped", reason: "missing recommender create payload" };
  clearOperationTombstone(operation, context, id, context.profileId);
  // Devices pull the row as stored: without a link to a friend deleted
  // since, and with the friend's current name.
  return { status: "applied", canonicalPayload: { ...result.row } };
}

/**
 * An episode mark is only ever set (src/lib/episodeMarks.ts): a create stores
 * it or replaces its state, and the newest edit of each wins. One whose show
 * is gone is refused rather than stored, because nothing would remove it.
 */
function applyEpisodeMarkOperation(
  operation: ApplySyncOperationInput,
  context: ApplySyncOperationContext,
): ApplySyncOperationResult {
  if (operation.action !== "create") {
    return { status: "skipped", reason: `unsupported episode mark action ${operation.action}` };
  }
  const mark = readEpisodeMark(operation.payload);
  if (
    !mark ||
    operation.entityId !== episodeMarkId(mark.showId, mark.seasonNumber, mark.episodeNumber)
  ) {
    return { status: "skipped", reason: "invalid episode mark" };
  }
  if (!hasMarkedShow(context.profileId, mark.showId)) {
    return { status: "skipped", reason: "stale episode mark after its show's delete" };
  }
  const row = storeEpisodeMark(context.accountId, context.profileId, mark);
  if (!row) return { status: "skipped", reason: "stale episode mark" };
  return { status: "applied", canonicalPayload: { ...row } };
}

function applyContactOperation(
  operation: ApplySyncOperationInput,
  context: ApplySyncOperationContext,
): ApplySyncOperationResult {
  const payload = objectPayload(operation.payload);
  const id = stableEntityId(operation, payload);
  if (!id) return { status: "skipped", reason: "missing contact id" };
  const existingUpdatedAt = getExistingTimestamp("contacts", id, context.profileId, "updatedAt");
  const incomingUpdatedAt = incomingTimestamp(payload, operation.createdAt, "updatedAt");

  if (operation.action === "delete") {
    if (!shouldApplyIncomingChange(existingUpdatedAt, operation.createdAt)) {
      return { status: "skipped", reason: "stale contact delete" };
    }
    db.prepare("DELETE FROM contacts WHERE id = ? AND profileId = ?").run(id, context.profileId);
    recordDeleteTombstone(operation, context, id, context.profileId);
    return { status: "applied" };
  }

  if (operation.action === "update") {
    // An update carries only the fields it changes; a name it sends must
    // not be blank.
    if (
      !payload ||
      (Object.hasOwn(payload, "name") && (typeof payload.name !== "string" || !payload.name.trim()))
    ) {
      return { status: "skipped", reason: "missing contact update payload" };
    }
    if (operationIsStaleAgainstTombstone(operation, context, id, context.profileId)) {
      return { status: "skipped", reason: "stale contact update after delete" };
    }
    const updates = pickColumns(
      typeof payload.name === "string" ? { ...payload, name: payload.name.trim() } : payload,
      CONTACT_UPDATABLE_COLUMNS,
    );
    if (Object.keys(updates).length === 0) {
      return { status: "skipped", reason: "no supported contact updates" };
    }
    const kept = newerFields(
      updates,
      fieldEditTimes(context.profileId, "contact", id),
      incomingUpdatedAt,
    );
    const built = buildUpdateClause(CONTACT_UPDATABLE_COLUMNS, kept);
    if (!built) return { status: "skipped", reason: "stale contact update" };
    applyNewerUpdate("contacts", built, incomingUpdatedAt, id, context.profileId);
    recordFieldEdits(context.profileId, "contact", id, Object.keys(kept), incomingUpdatedAt);
    return { status: "applied", lostFields: lostFields(updates, kept) };
  }

  if (operation.action === "create") {
    if (!payload || typeof payload.name !== "string" || !payload.name.trim()) {
      return { status: "skipped", reason: "missing contact create payload" };
    }
    if (operationIsStaleAgainstTombstone(operation, context, id, context.profileId)) {
      return { status: "skipped", reason: "stale contact create after delete" };
    }
    db.prepare(
      `
      INSERT OR IGNORE INTO contacts (id, userId, profileId, name, friendProfileId, secret, updatedAt)
      VALUES (?, ?, ?, ?, ?, ?, ?)
    `,
    ).run(
      id,
      context.accountId,
      context.profileId,
      payload.name.trim(),
      nullableString(payload.friendProfileId) ?? nullableString(payload.profileId),
      nullableString(payload.secret),
      incomingUpdatedAt,
    );
    clearOperationTombstone(operation, context, id, context.profileId);
    return { status: "applied" };
  }

  return { status: "skipped", reason: `unsupported contact action ${operation.action}` };
}

// A profile's name and picture, edited on a device and synced like any
// other edit, so a device can change them offline. Only an update exists:
// a profile is created by the profile routes or by a device adding its own
// (`POST /api/sync/profiles`), and deleted by the profile routes. A device
// edits only the profile it syncs, so the operation's entity is that
// profile. Newest edit wins field by field, as for a friend's name, and
// the web's edit route records its times too (routes/profiles.ts).
function applyProfileOperation(
  operation: ApplySyncOperationInput,
  context: ApplySyncOperationContext,
): ApplySyncOperationResult {
  const payload = objectPayload(operation.payload);
  const id = stableEntityId(operation, payload);
  if (id !== context.profileId) return { status: "skipped", reason: "profile mismatch" };
  if (operation.action !== "update" || !payload) {
    return { status: "skipped", reason: `unsupported profile action ${operation.action}` };
  }
  const updates: Record<string, unknown> = {};
  if (Object.hasOwn(payload, "name")) {
    if (typeof payload.name !== "string" || !payload.name.trim()) {
      return { status: "skipped", reason: "invalid profile name" };
    }
    updates.name = payload.name.trim();
  }
  const picture = readPictureFields(payload);
  if (!picture.ok) return { status: "skipped", reason: "invalid profile picture" };
  if (picture.initials !== undefined) updates.initials = picture.initials;
  if (picture.color !== undefined) updates.color = picture.color;
  if (Object.keys(updates).length === 0) {
    return { status: "skipped", reason: "no supported profile updates" };
  }

  const incomingUpdatedAt = incomingTimestamp(payload, operation.createdAt, "updatedAt");
  const kept = newerFields(updates, fieldEditTimes(id, "profile", id), incomingUpdatedAt);
  const built = buildUpdateClause(PROFILE_UPDATABLE_COLUMNS, kept);
  if (!built) return { status: "skipped", reason: "stale profile update" };
  db.prepare(`UPDATE profiles SET ${built.setClause} WHERE id = ?`).run(...built.values, id);
  recordFieldEdits(id, "profile", id, Object.keys(kept), incomingUpdatedAt);
  return { status: "applied", lostFields: lostFields(updates, kept) };
}

function stableEntityId(
  operation: ApplySyncOperationInput,
  payload: Record<string, unknown> | null,
): string | null {
  return (
    operation.entityId ||
    nullableString(payload?.id) ||
    (operation.action === "create" ? operation.operationId : null)
  );
}

function recordDeleteTombstone(
  operation: ApplySyncOperationInput,
  context: ApplySyncOperationContext,
  entityId: string,
  profileId: string,
): void {
  recordSyncTombstone({
    accountId: context.accountId,
    profileId,
    entityType: operation.entityType,
    entityId,
    deletedAt: operation.createdAt,
    operationId: operation.operationId,
  });
}

function operationIsStaleAgainstTombstone(
  operation: ApplySyncOperationInput,
  context: ApplySyncOperationContext,
  entityId: string,
  profileId: string,
): boolean {
  return isStaleAgainstTombstone({
    accountId: context.accountId,
    profileId,
    entityType: operation.entityType,
    entityId,
    incomingAt: operation.createdAt,
  });
}

// A row created again under a deleted id starts afresh: its tombstone and
// its fields' edit times from before go.
function clearOperationTombstone(
  operation: ApplySyncOperationInput,
  context: ApplySyncOperationContext,
  entityId: string,
  profileId: string,
): void {
  clearSyncTombstone({
    accountId: context.accountId,
    profileId,
    entityType: operation.entityType,
    entityId,
  });
  const entityType = operation.entityType;
  if (entityType === "show" || entityType === "recommendation" || entityType === "contact") {
    clearFieldEdits(context.profileId, entityType, entityId);
  }
}

// The progress version decides these, so the newest-edit rule leaves them.
const VERSIONED_PROGRESS_FIELDS: ReadonlySet<string> = new Set([
  "currentSeason",
  "currentEpisode",
  "lastWatchedAt",
]);

function pickColumns(
  payload: Record<string, unknown>,
  columns: ReadonlySet<string>,
): Record<string, unknown> {
  return Object.fromEntries(Object.entries(payload).filter(([key]) => columns.has(key)));
}

// The row's updatedAt never goes back: an older edit can still win the
// fields nobody edited since, and devices take a pulled row only when it is
// at least as new as theirs.
function applyNewerUpdate(
  table: "shows" | "recommendations" | "contacts",
  built: { setClause: string; values: unknown[] },
  editedAt: number,
  id: string,
  profileId: string,
): void {
  db.prepare(
    `UPDATE ${table} SET ${built.setClause}, updatedAt = MAX(COALESCE(updatedAt, 0), ?) WHERE id = ? AND profileId = ?`,
  ).run(...built.values, editedAt, id, profileId);
}

function objectPayload(payload: unknown): Record<string, unknown> | null {
  return payload && typeof payload === "object" && !Array.isArray(payload)
    ? (payload as Record<string, unknown>)
    : null;
}

function normalizeShowUpdatePayload(payload: Record<string, unknown>): Record<string, unknown> {
  const updates: Record<string, unknown> = {};

  copyNullableString(payload, updates, "title");
  copyNullableString(payload, updates, "service");
  copyNumber(payload, updates, "tmdbId");
  copyNumber(payload, updates, "currentSeason");
  copyNumber(payload, updates, "currentEpisode");
  copyNullableString(payload, updates, "status");
  copyNullableString(payload, updates, "posterUrl");
  copyNullableString(payload, updates, "nextEpisodeReleaseDate");
  copyNullableString(payload, updates, "lastAiredDate");
  copyNumber(payload, updates, "totalSeasons");
  copyNumber(payload, updates, "totalEpisodes");
  if (Object.hasOwn(payload, "tmdbData")) {
    updates.tmdbData = normalizeJsonText(payload.tmdbData);
  }
  copyBooleanInteger(payload, updates, "isArchived");
  copyNullableString(payload, updates, "lastAcknowledgedEpisode");
  copyNumber(payload, updates, "rating");
  if (Object.hasOwn(payload, "suggestToOthers")) {
    updates.suggestToOthers = flagToSqliteInteger(payload.suggestToOthers);
  }
  copyNullableString(payload, updates, "comments");
  copyNumber(payload, updates, "lastWatchedAt");
  copyNumber(payload, updates, "startedAt");

  return updates;
}

function normalizeShowPayload(payload: Record<string, unknown>): Record<string, unknown> {
  return {
    ...payload,
    tmdbData: normalizeJsonText(payload.tmdbData),
    isArchived:
      booleanToSqliteInteger(payload.isArchived) ?? nullableNumber(payload.isArchived) ?? 0,
  };
}

function normalizeSourceUpdatePayload(payload: Record<string, unknown>): Record<string, unknown> {
  const updates: Record<string, unknown> = {};

  copyNullableString(payload, updates, "name", { trim: true });
  copyNullableString(payload, updates, "type");
  copyBooleanInteger(payload, updates, "isActive");
  copyNullableString(payload, updates, "networkName");
  copyNullableString(payload, updates, "aliasForSourceId");
  copyNullableString(payload, updates, "providedBySourceId");
  copyNumber(payload, updates, "suspendedAt");

  return updates;
}

function hasAnyKey(updates: Record<string, unknown>, keys: string[]): boolean {
  return keys.some((key) => Object.hasOwn(updates, key));
}

function readBaseVersions(payload: Record<string, unknown>): {
  progress: number | null;
  availability: number | null;
  details: number | null;
  relationships: number | null;
} {
  const raw = objectPayload(payload.baseVersions);
  return {
    progress: nullableNumber(raw?.progress),
    availability: nullableNumber(raw?.availability),
    details: nullableNumber(raw?.details),
    relationships: nullableNumber(raw?.relationships),
  };
}

function sourceConcernIsStale(
  changed: boolean,
  baseVersion: number | null,
  currentVersion: number | undefined,
): boolean {
  return changed && currentVersion != null && baseVersion != null && baseVersion !== currentVersion;
}

function sourceHasUnversionedConcernChange({
  changesAvailability,
  changesDetails,
  changesRelationships,
  baseVersions,
}: {
  changesAvailability: boolean;
  changesDetails: boolean;
  changesRelationships: boolean;
  baseVersions: {
    progress?: number | null;
    availability: number | null;
    details: number | null;
    relationships: number | null;
  };
}): boolean {
  return (
    (changesAvailability && baseVersions.availability == null) ||
    (changesDetails && baseVersions.details == null) ||
    (changesRelationships && baseVersions.relationships == null)
  );
}

function getShowRow(id: string, profileId: string): ShowProgressRow | null {
  const row = db
    .prepare(
      "SELECT id, profileId, status, isArchived, mediaType, currentSeason, currentEpisode, progressVersion, startedAt FROM shows WHERE id = ? AND profileId = ?",
    )
    .get(id, profileId) as ShowProgressRow | undefined;
  return row ?? null;
}

function showPayload(id: string, profileId: string): Record<string, unknown> | undefined {
  const row = db
    .prepare("SELECT * FROM shows WHERE id = ? AND profileId = ?")
    .get(id, profileId) as Record<string, unknown> | undefined;
  if (!row) return undefined;
  return {
    ...row,
    isArchived: row.isArchived === 1,
    suggestToOthers: row.suggestToOthers === 1,
    tmdbData: parseJsonPayload(row.tmdbData),
  };
}

interface ShowProgressRow {
  id: string;
  profileId: string;
  status: string;
  isArchived: 0 | 1;
  mediaType: string;
  startedAt: number | null;
  currentSeason: number;
  currentEpisode: number;
  progressVersion: number;
}

function getSourceRow(id: string, profileId: string): SourceVersionRow | null {
  const row = db
    .prepare("SELECT * FROM sources WHERE id = ? AND profileId = ?")
    .get(id, profileId) as SourceVersionRow | undefined;
  return row ?? null;
}

function getSourceRows(profileId: string): SourceRow[] {
  return db.prepare("SELECT * FROM sources WHERE profileId = ?").all(profileId) as SourceRow[];
}

function sourceNameExists(profileId: string, name: string, exceptId: string): boolean {
  const row = db
    .prepare("SELECT id FROM sources WHERE profileId = ? AND LOWER(name) = LOWER(?) AND id != ?")
    .get(profileId, name.trim(), exceptId);
  return Boolean(row);
}

function sourcePayload(id: string, profileId: string): Record<string, unknown> | undefined {
  const row = getSourceRow(id, profileId);
  if (!row) return undefined;
  return {
    id: row.id,
    profileId: row.profileId,
    name: row.name,
    type: row.type,
    isActive: row.isActive,
    networkName: row.networkName,
    aliasForSourceId: row.aliasForSourceId,
    providedBySourceId: row.providedBySourceId,
    suspendedAt: row.suspendedAt,
    detailsVersion: row.detailsVersion,
    availabilityVersion: row.availabilityVersion,
    relationshipVersion: row.relationshipVersion,
    updatedAt: row.updatedAt,
  };
}

interface SourceVersionRow {
  id: string;
  profileId: string;
  name: string;
  type: string;
  isActive: number;
  networkName: string | null;
  aliasForSourceId: string | null;
  providedBySourceId: string | null;
  suspendedAt: number | null;
  detailsVersion: number;
  availabilityVersion: number;
  relationshipVersion: number;
  updatedAt: number;
}

function normalizeJsonText(value: unknown): string | null {
  if (value == null || value === "") return null;
  return typeof value === "string" ? value : JSON.stringify(value);
}

function parseJsonPayload(value: unknown): unknown {
  if (typeof value !== "string" || value.length === 0) return value ?? null;
  try {
    return JSON.parse(value);
  } catch {
    return value;
  }
}

function normalizeSourceType(value: string): SourceRow["type"] {
  return value === "ota" ? "ota" : "streaming";
}

function normalizeSourceActive(value: unknown): SourceRow["isActive"] {
  const normalized = booleanToSqliteInteger(value) ?? nullableNumber(value) ?? 1;
  return normalized === 0 ? 0 : 1;
}

function copyNullableString(
  source: Record<string, unknown>,
  target: Record<string, unknown>,
  key: string,
  options: { trim?: boolean } = {},
): void {
  if (!Object.hasOwn(source, key)) return;
  const value = nullableString(source[key]);
  target[key] = options.trim ? value?.trim() || null : value;
}

function copyNumber(
  source: Record<string, unknown>,
  target: Record<string, unknown>,
  key: string,
): void {
  if (!Object.hasOwn(source, key)) return;
  target[key] = nullableNumber(source[key]);
}

function copyBooleanInteger(
  source: Record<string, unknown>,
  target: Record<string, unknown>,
  key: string,
): void {
  if (!Object.hasOwn(source, key)) return;
  target[key] = booleanToSqliteInteger(source[key]) ?? nullableNumber(source[key]);
}

// A flag stored NOT NULL: anything but true or 1 is off.
function flagToSqliteInteger(value: unknown): 0 | 1 {
  return value === true || value === 1 ? 1 : 0;
}

function booleanToSqliteInteger(value: unknown): number | null {
  if (typeof value === "boolean") return value ? 1 : 0;
  return null;
}

function incomingTimestamp(
  payload: Record<string, unknown> | null,
  fallback: number,
  key: "updatedAt",
): number {
  return nullableNumber(payload?.[key]) ?? fallback;
}

function shouldApplyIncomingChange(existing: number | null, incoming: number): boolean {
  return existing === null || incoming >= existing;
}

function getExistingTimestamp(
  table: "shows" | "sources" | "recommendations" | "contacts",
  id: string,
  profileId: string,
  column: "updatedAt",
): number | null {
  const row = db
    .prepare(`SELECT ${column} FROM ${table} WHERE id = ? AND profileId = ?`)
    .get(id, profileId) as Record<string, unknown> | undefined;
  return nullableNumber(row?.[column]);
}

function nullableString(value: unknown): string | null {
  return typeof value === "string" && value.length > 0 ? value : null;
}

function nullableNumber(value: unknown): number | null {
  return typeof value === "number" && Number.isFinite(value) ? value : null;
}
