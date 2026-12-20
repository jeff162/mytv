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
  VERSIONED_PROGRESS_FIELDS,
  watchedBeatsWatchLater,
} from "../showProgress";
import { isValidRating } from "../../src/lib/showRating";
import { isShowStatus } from "../../src/lib/showStatus";
import { readMediaType } from "../../src/lib/titleIdentity";
import type { RecommendationRow, ShowRow, SourceRow } from "../db/types";
import { normalizeSourceLinks, validateSourceLinks } from "../sourceRelations";
import {
  changedSourceGroups,
  changesUnversionedSourceGroup,
  readSourceBaseVersions,
  SOURCE_VERSION_GROUPS,
  STALE_SOURCE_VERSION,
  staleSourceGroup,
  withoutSourceChangesAlreadyMade,
} from "../../src/lib/sourceVersions";
import { readPictureFields, readSearchForMatches } from "./profileCreation";
import { applyHouseholdSourcesChange, readHouseholdSourcesChange } from "./householdSources";
import {
  hasMarkedShow,
  readEpisodeMarkEdits,
  recordEpisodeMarks,
  storeEpisodeMark,
} from "./episodeMarks";
import { insertRecommender } from "./recommenders";
import { episodeMarkId, readEpisodeMark, specialsWatched } from "../../src/lib/episodeMarks";
import { isRecommenderParentKind } from "../../src/lib/recommenders";
import { friendProfileIdFor } from "../friendLink";
import { readSourceType } from "../sourceType";
import { insertRecommendation, insertShow, insertSource } from "../rowInserts";
import { RECOMMENDATION_SELECT, SHOW_SELECT, withoutTitleFields } from "../titles";
import { showSyncPayload } from "./profileSnapshot";
import {
  copyPayload,
  editedFieldsOf,
  editsForKeptCopy,
  keptCopyOf,
  type TitleCopyKind,
} from "./titleCopies";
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
  /**
   * The log the operation belongs to: a profile's id, or
   * HOUSEHOLD_SOURCE_SCOPE_ID for a change to the household source list.
   * A source change goes to the list this names.
   */
  profileId: string;
}

export interface ApplySyncOperationResult {
  status: "applied" | "skipped";
  reason?: string;
  canonicalPayload?: Record<string, unknown>;
  /** The row it was applied to, when the one it names was combined into that. */
  entityId?: string;
  /** Fields of an applied update that lost to newer edits made elsewhere. */
  lostFields?: string[];
}

// The server's rules for a pushed change, by kind of data (ADR-006):
// - A delete leaves a tombstone. A create made no later than it is refused, and
//   so are any update of a row that is gone and a delete of a row edited since
//   the delete was made. A create after the delete starts the row afresh.
// - A field without a version goes to the newest edit of that field
//   (sync_field_edits), not of the row, so edits of different fields both
//   keep. A field that loses comes back in lostFields for the device to tell
//   its user; the rest of the update applies.
// - Show progress carries the progressVersion its device last saw. A stale
//   one is refused unless it moves the position farther (showProgress.ts).
//   Episode marks are judged one by one, newest edit winning.
// - A source's details, availability and links are versioned separately, and
//   a change based on an older version of its group is refused.
// - A row's updatedAt never goes back (applyNewerUpdate).
// - Received, sent and recommender rows are only created, so a replayed
//   create is ignored by id.
// - A title's details (poster, dates, TMDB data) are no edit of a show or
//   recommendation, and sync on their own (services/titleSync.ts).
// - A change to a copy of a title that was combined into another goes to
//   the copy kept (redirectToKeptCopy).
// - canonicalPayload replaces the logged payload, so devices pull the row as
//   the server resolved it.
//
// routes/sync.ts reads a refusal's `reason` text: COLLISION_REASONS are held
// for the device's user, "unsupported …" and "no supported …" stay in the log
// for newer clients, and anything else is dropped and reported to the device.
export function applySyncOperation(
  operation: ApplySyncOperationInput,
  context: ApplySyncOperationContext,
): ApplySyncOperationResult {
  if (operation.profileId !== context.profileId) {
    return { status: "skipped", reason: "profile mismatch" };
  }
  return redirectToKeptCopy(operation, context) ?? applyToNamedRow(operation, context);
}

// A device may still send changes to a copy of a title the server has since
// combined into another (services/titleCopies.ts). Returns null when the
// operation's row was not, and the operation applies as it is.
// - A create brings the copy back, to be combined again with what it holds:
//   it comes from a device adding a profile with its own copy of every row.
// - A delete is dropped: the device removed a copy, not the title.
function redirectToKeptCopy(
  operation: ApplySyncOperationInput,
  context: ApplySyncOperationContext,
): ApplySyncOperationResult | null {
  const { profileId } = context;
  const { entityType, action } = operation;
  const payload = objectPayload(operation.payload);
  const applyTo = (entityId: string, changed: Record<string, unknown> | null) => ({
    ...applyToNamedRow({ ...operation, entityId, payload: changed }, context),
    entityId,
  });

  if (entityType === "show" || entityType === "recommendation") {
    const id = stableEntityId(operation, payload);
    const keptId = id && keptCopyOf(profileId, entityType, id);
    if (!id || !keptId) return null;
    if (action === "create") {
      clearSyncTombstone({ profileId, entityType, entityId: id });
      return null;
    }
    if (action === "delete") return { status: "applied" };
    if (action !== "update" || !payload) return null;
    const { edits, notesKept } = editsForKeptCopy(profileId, entityType, keptId, payload);
    const result = edits && applyTo(keptId, edits);
    if (result && (result.status === "applied" || !notesKept)) return result;
    // The notes are in, or there was nothing to apply, so the change is not
    // refused; what else it carried is reported as lost.
    return {
      status: "applied",
      entityId: keptId,
      canonicalPayload: copyPayload(profileId, entityType, keptId),
      lostFields: edits ? editedFieldsOf(edits) : [],
    };
  }

  if (entityType === "recommender" && operation.entityId) {
    const parent = /^(show|recommendation):(.+?):(?:contact|name):/.exec(operation.entityId);
    if (!parent) return null;
    const [, parentKind, parentId] = parent;
    const keptId = keptCopyOf(profileId, parentKind as TitleCopyKind, parentId);
    if (!keptId) return null;
    const rest = operation.entityId.slice(`${parentKind}:${parentId}`.length);
    const id = `${parentKind}:${keptId}${rest}`;
    return applyTo(id, payload && { ...payload, id, parentId: keptId });
  }

  if (entityType === "episode_mark") {
    const mark = readEpisodeMark(payload);
    const keptId = mark && keptCopyOf(profileId, "show", mark.showId);
    if (!mark || !keptId) return null;
    const id = episodeMarkId(keptId, mark.seasonNumber, mark.episodeNumber);
    return applyTo(id, { ...mark, id, showId: keptId });
  }
  return null;
}

function applyToNamedRow(
  operation: ApplySyncOperationInput,
  context: ApplySyncOperationContext,
): ApplySyncOperationResult {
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
  // A create without a status is watching, as the column's default says.
  const status = payload?.status;
  if (
    payload &&
    Object.hasOwn(payload, "status") &&
    !isShowStatus(status) &&
    !(operation.action === "create" && status == null)
  ) {
    return { status: "skipped", reason: "invalid show status" };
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

    if (!existingShow) {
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
      recordEpisodeMarks(context.profileId, id, marks);
    }
    // A versioned progress edit was judged above, with the watch time it
    // brings; every other field goes to the newest edit of that field.
    const kept = newerFields(
      updates,
      fieldEditTimes(context.profileId, "show", id),
      incomingUpdatedAt,
      changesProgress && baseVersions.progress != null ? VERSIONED_PROGRESS_FIELDS : undefined,
    );
    if (Object.keys(kept).length === 0) {
      return marks.length > 0 && existingShow
        ? { status: "applied", canonicalPayload: showPayload(id, context.profileId) }
        : { status: "skipped", reason: "stale show update" };
    }
    if (
      hasAnyKey(kept, ["currentSeason", "currentEpisode"]) &&
      watchedBeatsWatchLater(updates, existingShow)
    ) {
      kept.status = "watching";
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
      Object.keys(kept).filter((field) => field !== "progressVersion"),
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
    if (existingShow) {
      return applyShowCreateToExisting(id, payload, incomingUpdatedAt, context);
    }
    const show = normalizeShowPayload(payload);
    const specials = specialsWatched(show.currentSeason, show.currentEpisode, incomingUpdatedAt);
    if (specials) Object.assign(show, { currentSeason: 1, currentEpisode: 0 });
    const inserted = insertShow(
      {
        id,
        profileId: context.profileId,
        title: show.title as string,
        service: nullableString(show.service),
        mediaType,
        tmdbId: nullableNumber(show.tmdbId),
        currentSeason: nullableNumber(show.currentSeason),
        currentEpisode: nullableNumber(show.currentEpisode),
        progressVersion: nullableNumber(show.progressVersion),
        status: nullableString(show.status),
        isArchived: (booleanToSqliteInteger(show.isArchived) ?? nullableNumber(show.isArchived)) as
          ShowRow["isArchived"] | null,
        lastAcknowledgedEpisode: nullableString(show.lastAcknowledgedEpisode),
        rating: nullableNumber(show.rating),
        suggestToOthers: flagToSqliteInteger(show.suggestToOthers),
        comments: nullableString(show.comments),
        lastWatchedAt: nullableNumber(show.lastWatchedAt),
        createdAt: operation.createdAt,
        updatedAt: incomingUpdatedAt,
        watchingSpecials: flagToSqliteInteger(show.watchingSpecials),
      },
      "ignore",
    );
    clearOperationTombstone(operation, context, id, context.profileId);
    if (specials && inserted.changes > 0) {
      recordEpisodeMarks(context.profileId, id, specials);
    }
    return { status: "applied", canonicalPayload: showPayload(id, context.profileId) };
  }

  return { status: "skipped", reason: `unsupported show action ${operation.action}` };
}

// A create for a show this profile already has: one sent again after its
// response was lost, or a second device adding a profile the server kept
// (`POST /api/sync/profiles`), which sends its copy of every show they share.
// Its fields are judged as an update's are, newest winning field by field,
// so neither copy is dropped unseen:
// - Only the fields that differ from the server's are judged, so a create
//   sent again changes nothing and reports nothing.
// - A create carries the device's whole row with one time, its updatedAt,
//   not a time per field. A field the server has an edit time for is judged
//   against that, any other against the server row's updatedAt, so a field
//   the device never changed does not undo a newer change made here.
// - A field that loses is reported in lostFields, for the device to tell its
//   user, as for an update.
function applyShowCreateToExisting(
  id: string,
  payload: Record<string, unknown>,
  incomingUpdatedAt: number,
  context: ApplySyncOperationContext,
): ApplySyncOperationResult {
  const existing = db
    .prepare(`${SHOW_SELECT} WHERE shows.id = ? AND shows.profileId = ?`)
    .get(id, context.profileId) as ShowRow;
  const incoming = normalizeShowUpdatePayload(payload);
  // As in an update: a position in the specials is marks, not a position.
  const specials = specialsWatched(
    incoming.currentSeason,
    incoming.currentEpisode,
    incomingUpdatedAt,
  );
  if (specials) {
    delete incoming.currentSeason;
    delete incoming.currentEpisode;
    recordEpisodeMarks(context.profileId, id, specials);
  }
  const stored = existing as unknown as Record<string, unknown>;
  const changed = Object.fromEntries(
    Object.entries(incoming).filter(([field, value]) => value !== stored[field]),
  );
  const editTimes = fieldEditTimes(context.profileId, "show", id);
  const kept = newerFields(
    changed,
    new Map(
      Object.keys(changed).map((field) => [field, editTimes.get(field) ?? existing.updatedAt]),
    ),
    incomingUpdatedAt,
  );
  if (hasAnyKey(kept, ["currentSeason", "currentEpisode"])) {
    kept.progressVersion = existing.progressVersion + 1;
  }
  const built = buildUpdateClause(SHOW_UPDATABLE_COLUMNS, kept);
  if (built) {
    applyNewerUpdate("shows", built, incomingUpdatedAt, id, context.profileId);
    recordFieldEdits(
      context.profileId,
      "show",
      id,
      Object.keys(kept).filter((field) => field !== "progressVersion"),
      incomingUpdatedAt,
    );
  }
  return {
    status: "applied",
    canonicalPayload: showPayload(id, context.profileId),
    lostFields: lostFields(changed, kept),
  };
}

function applySourceOperation(
  operation: ApplySyncOperationInput,
  context: ApplySyncOperationContext,
): ApplySyncOperationResult {
  const payload = objectPayload(operation.payload);
  const id = stableEntityId(operation, payload);
  const scopeId = context.profileId;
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
    const baseVersions = readSourceBaseVersions(payload.baseVersions);
    const updates = withoutSourceChangesAlreadyMade(
      normalizeSourceLinks(normalizeSourceUpdatePayload(payload)),
      baseVersions,
      existingSource,
    );
    const changedGroups = changedSourceGroups(updates);

    if (!existingSource) {
      return { status: "skipped", reason: "stale source update after delete" };
    }
    // Both columns are required, so writing either as null would throw and
    // stop the rest of the push.
    if (Object.hasOwn(updates, "name") && updates.name == null) {
      return { status: "skipped", reason: "missing source name" };
    }
    if (Object.hasOwn(updates, "type") && !readSourceType(updates.type)) {
      return { status: "skipped", reason: "invalid source type" };
    }
    // Everything it would write is already there, so it is applied as is.
    if (existingSource && changedGroups.length === 0 && hasSourceField(payload)) {
      return { status: "applied", canonicalPayload: sourcePayload(id, scopeId) };
    }
    const staleGroup = staleSourceGroup(updates, baseVersions, existingSource);
    if (staleGroup) return { status: "skipped", reason: STALE_SOURCE_VERSION[staleGroup] };
    if (
      changesUnversionedSourceGroup(updates, baseVersions) &&
      !shouldApplyIncomingChange(existingUpdatedAt, incomingUpdatedAt)
    ) {
      return { status: "skipped", reason: "stale source update" };
    }
    if (typeof updates.name === "string" && sourceNameExists(scopeId, updates.name, id)) {
      return { status: "skipped", reason: "duplicate source name" };
    }
    if (changedGroups.includes("relationships")) {
      const validationError = validateSourceLinks(id, getSourceRows(scopeId), updates);
      if (validationError) {
        return { status: "skipped", reason: `invalid source relationship: ${validationError}` };
      }
    }

    for (const group of changedGroups) {
      const column = SOURCE_VERSION_GROUPS[group].column;
      updates[column] = (existingSource?.[column] ?? 0) + 1;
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
    const sourceType = readSourceType(payload.type);
    if (!sourceType) return { status: "skipped", reason: "invalid source type" };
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
    insertSource(
      {
        id,
        profileId: scopeId,
        name: trimmedName,
        type: sourceType,
        isActive,
        networkName: nullableString(payload.networkName),
        aliasForSourceId: normalizedLinks.aliasForSourceId,
        providedBySourceId: normalizedLinks.aliasForSourceId
          ? null
          : normalizedLinks.providedBySourceId,
        suspendedAt: nullableNumber(payload.suspendedAt),
        detailsVersion: nullableNumber(payload.detailsVersion),
        availabilityVersion: nullableNumber(payload.availabilityVersion),
        relationshipVersion: nullableNumber(payload.relationshipVersion),
        updatedAt: incomingUpdatedAt,
      },
      "ignore",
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
    insertRecommendation(
      {
        id,
        profileId: context.profileId,
        title: payload.title,
        notes: nullableString(payload.notes),
        service: nullableString(payload.service),
        mediaType,
        tmdbId: nullableNumber(payload.tmdbId),
        createdAt: operation.createdAt,
        updatedAt: incomingUpdatedAt,
      },
      "ignore",
    );
    clearOperationTombstone(operation, context, id, context.profileId);
    return { status: "applied" };
  }

  if (operation.action === "update") {
    // Sent by Flutter's Find on TMDB, and by its "Keep this device's
    // version" for a sync collision. An update carries only the fields it
    // changes; a title it sends must be text.
    if (!payload || (Object.hasOwn(payload, "title") && typeof payload.title !== "string")) {
      return { status: "skipped", reason: "missing recommendation update payload" };
    }
    if (!rowExists("recommendations", id, context.profileId)) {
      return { status: "skipped", reason: "stale recommendation update after delete" };
    }
    const updates = pickColumns(
      typeof payload.title === "string" ? { ...payload, title: payload.title.trim() } : payload,
      RECOMMENDATION_UPDATABLE_COLUMNS,
    );
    if (Object.hasOwn(updates, "tmdbId")) updates.tmdbId = nullableNumber(updates.tmdbId);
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
    const row = db
      .prepare(
        `${RECOMMENDATION_SELECT} WHERE recommendations.id = ? AND recommendations.profileId = ?`,
      )
      .get(id, context.profileId) as RecommendationRow | undefined;
    return {
      status: "applied",
      canonicalPayload: row && withoutTitleFields(row),
      lostFields: lostFields(updates, kept),
    };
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
      id, profileId, mediaType, tmdbId, contactId, receivedAt, friendProfileId, title
    )
    VALUES (?, ?, ?, ?, ?, ?, ?, ?)
  `,
  ).run(
    id,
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
      id, profileId, friendProfileId, mediaType, tmdbId, title, sentAt
    )
    VALUES (?, ?, ?, ?, ?, ?, ?)
  `,
  ).run(
    id,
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
  const row = storeEpisodeMark(context.profileId, mark);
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
    if (!rowExists("contacts", id, context.profileId)) {
      return { status: "skipped", reason: "stale contact update after delete" };
    }
    const updates = pickColumns(
      typeof payload.name === "string" ? { ...payload, name: payload.name.trim() } : payload,
      CONTACT_UPDATABLE_COLUMNS,
    );
    if (Object.hasOwn(updates, "friendProfileId")) {
      updates.friendProfileId = friendProfileIdFor(context.profileId, updates.friendProfileId);
    }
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
      INSERT OR IGNORE INTO contacts (id, profileId, name, friendProfileId, updatedAt)
      VALUES (?, ?, ?, ?, ?)
    `,
    ).run(
      id,
      context.profileId,
      payload.name.trim(),
      friendProfileIdFor(context.profileId, payload.friendProfileId),
      incomingUpdatedAt,
    );
    clearOperationTombstone(operation, context, id, context.profileId);
    return { status: "applied" };
  }

  return { status: "skipped", reason: `unsupported contact action ${operation.action}` };
}

// A profile's name, picture and Options, edited on a device and synced like
// any other edit, so a device can change them offline. Only an update
// exists: a profile is created by the profile routes or by a device adding
// its own (`POST /api/sync/profiles`), and deleted by the profile routes. A
// device edits only the profile it syncs, so the operation's entity is that
// profile. Newest edit wins field by field, as for a friend's name, and the
// web's edit routes record their times too (routes/profiles.ts). Joining or
// leaving the household source list is applied with its side effects
// (services/householdSources.ts).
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
  const searchForMatches = readSearchForMatches(payload);
  if (!searchForMatches.ok) return { status: "skipped", reason: "invalid searchForMatches" };
  if (searchForMatches.value !== undefined) updates.searchForMatches = searchForMatches.value;
  const household = readHouseholdSourcesChange(payload);
  if (household && "error" in household) return { status: "skipped", reason: household.error };
  if (Object.keys(updates).length === 0 && !household) {
    return { status: "skipped", reason: "no supported profile updates" };
  }

  const incomingUpdatedAt = incomingTimestamp(payload, operation.createdAt, "updatedAt");
  const lost: string[] = [];
  let applied = false;
  if (household) {
    const result = applyHouseholdSourcesChange(id, household, incomingUpdatedAt);
    if (!result.ok) return { status: "skipped", reason: result.error };
    if (result.stale) lost.push("useHouseholdSources");
    else applied = true;
  }
  const kept = newerFields(updates, fieldEditTimes(id, "profile", id), incomingUpdatedAt);
  const built = buildUpdateClause(PROFILE_UPDATABLE_COLUMNS, kept);
  if (built) {
    db.prepare(`UPDATE profiles SET ${built.setClause} WHERE id = ?`).run(...built.values, id);
    recordFieldEdits(id, "profile", id, Object.keys(kept), incomingUpdatedAt);
    applied = true;
  }
  if (!applied) return { status: "skipped", reason: "stale profile update" };
  return { status: "applied", lostFields: [...lostFields(updates, kept), ...lost] };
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
    profileId,
    entityType: operation.entityType,
    entityId,
  });
  const entityType = operation.entityType;
  if (entityType === "show" || entityType === "recommendation" || entityType === "contact") {
    clearFieldEdits(context.profileId, entityType, entityId);
  }
}

function rowExists(table: "recommendations" | "contacts", id: string, profileId: string): boolean {
  return !!db.prepare(`SELECT 1 FROM ${table} WHERE id = ? AND profileId = ?`).get(id, profileId);
}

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
  copyBooleanInteger(payload, updates, "isArchived");
  copyNullableString(payload, updates, "lastAcknowledgedEpisode");
  copyNumber(payload, updates, "rating");
  if (Object.hasOwn(payload, "suggestToOthers")) {
    updates.suggestToOthers = flagToSqliteInteger(payload.suggestToOthers);
  }
  if (Object.hasOwn(payload, "watchingSpecials")) {
    updates.watchingSpecials = flagToSqliteInteger(payload.watchingSpecials);
  }
  copyNullableString(payload, updates, "comments");
  copyNumber(payload, updates, "lastWatchedAt");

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

function hasSourceField(payload: Record<string, unknown>): boolean {
  return Object.keys(normalizeSourceUpdatePayload(payload)).length > 0;
}

function hasAnyKey(updates: Record<string, unknown>, keys: string[]): boolean {
  return keys.some((key) => Object.hasOwn(updates, key));
}

function readBaseVersions(payload: Record<string, unknown>): { progress: number | null } {
  return { progress: nullableNumber(objectPayload(payload.baseVersions)?.progress) };
}

function getShowRow(id: string, profileId: string): ShowProgressRow | null {
  const row = db
    .prepare(
      "SELECT id, profileId, status, currentSeason, currentEpisode, progressVersion FROM shows WHERE id = ? AND profileId = ?",
    )
    .get(id, profileId) as ShowProgressRow | undefined;
  return row ?? null;
}

function showPayload(id: string, profileId: string): Record<string, unknown> | undefined {
  const row = db
    .prepare(`${SHOW_SELECT} WHERE shows.id = ? AND shows.profileId = ?`)
    .get(id, profileId) as ShowRow | undefined;
  return row ? showSyncPayload(row) : undefined;
}

interface ShowProgressRow {
  id: string;
  profileId: string;
  status: string;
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
    .prepare(
      "SELECT id FROM sources WHERE profileId = ? AND match_key(name) = match_key(?) AND id != ?",
    )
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
