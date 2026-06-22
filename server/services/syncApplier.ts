/*
 * SPDX-License-Identifier: MIT
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import { db } from "../db";
import { getSourceScopeId } from "../sourceScope";
import {
  buildUpdateClause,
  CONTACT_UPDATABLE_COLUMNS,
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
  createdAt: string;
}

export interface ApplySyncOperationContext {
  accountId: string;
  profileId: string;
}

export interface ApplySyncOperationResult {
  status: 'applied' | 'skipped';
  reason?: string;
}

export function applySyncOperation(
  operation: ApplySyncOperationInput,
  context: ApplySyncOperationContext,
): ApplySyncOperationResult {
  if (operation.profileId !== context.profileId) {
    return { status: 'skipped', reason: 'profile mismatch' };
  }

  switch (operation.entityType) {
    case 'show':
      return applyShowOperation(operation, context);
    case 'source':
      return applySourceOperation(operation, context);
    case 'recommendation':
      return applyRecommendationOperation(operation, context);
    case 'contact':
      return applyContactOperation(operation, context);
    default:
      return { status: 'skipped', reason: `unsupported entityType ${operation.entityType}` };
  }
}

function applyShowOperation(
  operation: ApplySyncOperationInput,
  context: ApplySyncOperationContext,
): ApplySyncOperationResult {
  const payload = objectPayload(operation.payload);
  const id = stableEntityId(operation, payload);
  if (!id) return { status: 'skipped', reason: 'missing show id' };
  const existingUpdatedAt = getExistingTimestamp('shows', id, context.profileId, 'updatedAt');
  const incomingUpdatedAt = incomingTimestamp(payload, operation.createdAt, 'updatedAt');

  if (operation.action === 'delete') {
    if (!shouldApplyIncomingChange(existingUpdatedAt, operation.createdAt)) {
      return { status: 'skipped', reason: 'stale show delete' };
    }
    db.prepare("DELETE FROM shows WHERE id = ? AND profileId = ?").run(id, context.profileId);
    return { status: 'applied' };
  }

  if (operation.action === 'update') {
    if (!payload) return { status: 'skipped', reason: 'missing show update payload' };
    if (!shouldApplyIncomingChange(existingUpdatedAt, incomingUpdatedAt)) {
      return { status: 'skipped', reason: 'stale show update' };
    }
    const updates = normalizeShowPayload(payload);
    if (updates.currentEpisode !== undefined || updates.currentSeason !== undefined || updates.isArchived === 1) {
      updates.lastWatchedAt = updates.lastWatchedAt || operation.createdAt;
    }
    const built = buildUpdateClause(SHOW_UPDATABLE_COLUMNS, updates);
    if (!built) return { status: 'skipped', reason: 'no supported show updates' };
    db.prepare(`UPDATE shows SET ${built.setClause}, updatedAt = ? WHERE id = ? AND profileId = ?`)
      .run(...built.values, incomingUpdatedAt, id, context.profileId);
    return { status: 'applied' };
  }

  if (operation.action === 'create') {
    if (!payload || typeof payload.title !== 'string') {
      return { status: 'skipped', reason: 'missing show create payload' };
    }
    const show = normalizeShowPayload(payload);
    db.prepare(`
      INSERT OR IGNORE INTO shows (
        id, userId, profileId, title, service, tmdbId, currentSeason, currentEpisode,
        status, posterUrl, nextEpisodeReleaseDate, lastAiredDate, totalSeasons,
        totalEpisodes, tmdbData, isArchived, lastAcknowledgedEpisode, rating,
        comments, lastWatchedAt, createdAt, updatedAt
      )
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    `).run(
      id,
      context.accountId,
      context.profileId,
      show.title,
      nullableString(show.service),
      nullableNumber(show.tmdbId),
      nullableNumber(show.currentSeason) ?? 1,
      nullableNumber(show.currentEpisode) ?? 0,
      nullableString(show.status) ?? 'watching',
      nullableString(show.posterUrl),
      nullableString(show.nextEpisodeReleaseDate),
      nullableString(show.lastAiredDate),
      nullableNumber(show.totalSeasons),
      nullableNumber(show.totalEpisodes),
      normalizeJsonText(show.tmdbData),
      show.isArchived ? 1 : 0,
      nullableString(show.lastAcknowledgedEpisode),
      nullableNumber(show.rating),
      nullableString(show.comments),
      nullableString(show.lastWatchedAt),
      operation.createdAt,
      incomingUpdatedAt,
    );
    return { status: 'applied' };
  }

  return { status: 'skipped', reason: `unsupported show action ${operation.action}` };
}

function applySourceOperation(
  operation: ApplySyncOperationInput,
  context: ApplySyncOperationContext,
): ApplySyncOperationResult {
  const payload = objectPayload(operation.payload);
  const id = stableEntityId(operation, payload);
  const scopeId = getSourceScopeId(context.accountId, context.profileId);
  if (!id) return { status: 'skipped', reason: 'missing source id' };
  const existingUpdatedAt = getExistingTimestamp('sources', id, scopeId, 'updatedAt');
  const incomingUpdatedAt = incomingTimestamp(payload, operation.createdAt, 'updatedAt');

  if (operation.action === 'delete') {
    if (!shouldApplyIncomingChange(existingUpdatedAt, operation.createdAt)) {
      return { status: 'skipped', reason: 'stale source delete' };
    }
    db.prepare("UPDATE sources SET aliasForSourceId = NULL, updatedAt = CURRENT_TIMESTAMP WHERE profileId = ? AND aliasForSourceId = ?").run(scopeId, id);
    db.prepare("UPDATE sources SET providedBySourceId = NULL, updatedAt = CURRENT_TIMESTAMP WHERE profileId = ? AND providedBySourceId = ?").run(scopeId, id);
    db.prepare("DELETE FROM sources WHERE id = ? AND profileId = ?").run(id, scopeId);
    return { status: 'applied' };
  }

  if (operation.action === 'update') {
    if (!payload) return { status: 'skipped', reason: 'missing source update payload' };
    if (!shouldApplyIncomingChange(existingUpdatedAt, incomingUpdatedAt)) {
      return { status: 'skipped', reason: 'stale source update' };
    }
    const updates = { ...payload };
    if (typeof updates.name === 'string') updates.name = updates.name.trim();
    const built = buildUpdateClause(SOURCE_UPDATABLE_COLUMNS, updates);
    if (!built) return { status: 'skipped', reason: 'no supported source updates' };
    db.prepare(`UPDATE sources SET ${built.setClause}, updatedAt = ? WHERE id = ? AND profileId = ?`)
      .run(...built.values, incomingUpdatedAt, id, scopeId);
    return { status: 'applied' };
  }

  if (operation.action === 'create') {
    if (!payload || typeof payload.name !== 'string' || typeof payload.type !== 'string') {
      return { status: 'skipped', reason: 'missing source create payload' };
    }
    db.prepare(`
      INSERT OR IGNORE INTO sources (
        id, userId, profileId, name, type, isActive, networkName,
        aliasForSourceId, providedBySourceId, suspendedAt, updatedAt
      )
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    `).run(
      id,
      context.accountId,
      scopeId,
      payload.name.trim(),
      payload.type,
      payload.isActive ?? 1,
      nullableString(payload.networkName),
      nullableString(payload.aliasForSourceId),
      payload.aliasForSourceId ? null : nullableString(payload.providedBySourceId),
      nullableString(payload.suspendedAt),
      incomingUpdatedAt,
    );
    return { status: 'applied' };
  }

  return { status: 'skipped', reason: `unsupported source action ${operation.action}` };
}

function applyRecommendationOperation(
  operation: ApplySyncOperationInput,
  context: ApplySyncOperationContext,
): ApplySyncOperationResult {
  const payload = objectPayload(operation.payload);
  const id = stableEntityId(operation, payload);
  if (!id) return { status: 'skipped', reason: 'missing recommendation id' };
  const existingUpdatedAt = getExistingTimestamp('recommendations', id, context.profileId, 'updatedAt');
  const incomingUpdatedAt = incomingTimestamp(payload, operation.createdAt, 'updatedAt');

  if (operation.action === 'delete') {
    if (!shouldApplyIncomingChange(existingUpdatedAt, operation.createdAt)) {
      return { status: 'skipped', reason: 'stale recommendation delete' };
    }
    db.prepare("DELETE FROM recommendations WHERE id = ? AND profileId = ?").run(id, context.profileId);
    return { status: 'applied' };
  }

  if (operation.action === 'create') {
    if (!payload || typeof payload.title !== 'string') {
      return { status: 'skipped', reason: 'missing recommendation create payload' };
    }
    db.prepare(`
      INSERT OR IGNORE INTO recommendations (
        id, userId, profileId, title, recommender, notes, service, tmdbId, posterUrl, createdAt, updatedAt
      )
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    `).run(
      id,
      context.accountId,
      context.profileId,
      payload.title,
      nullableString(payload.recommender),
      nullableString(payload.notes),
      nullableString(payload.service),
      nullableNumber(payload.tmdbId),
      nullableString(payload.posterUrl),
      operation.createdAt,
      incomingUpdatedAt,
    );
    return { status: 'applied' };
  }

  if (operation.action === 'update') {
    if (!payload || typeof payload.title !== 'string') {
      return { status: 'skipped', reason: 'missing recommendation update payload' };
    }
    if (!shouldApplyIncomingChange(existingUpdatedAt, incomingUpdatedAt)) {
      return { status: 'skipped', reason: 'stale recommendation update' };
    }

    const updates = {
      ...payload,
      title: payload.title.trim(),
    };

    const built = buildUpdateClause(RECOMMENDATION_UPDATABLE_COLUMNS, updates);
    if (!built) return { status: 'skipped', reason: 'no supported recommendation updates' };

    db.prepare(`UPDATE recommendations SET ${built.setClause}, updatedAt = ? WHERE id = ? AND profileId = ?`)
      .run(...built.values, incomingUpdatedAt, id, context.profileId);

    return { status: 'applied' };
  }

  return { status: 'skipped', reason: `unsupported recommendation action ${operation.action}` };
}

function applyContactOperation(
  operation: ApplySyncOperationInput,
  context: ApplySyncOperationContext,
): ApplySyncOperationResult {
  const payload = objectPayload(operation.payload);
  const id = stableEntityId(operation, payload);
  if (!id) return { status: 'skipped', reason: 'missing contact id' };
  const existingUpdatedAt = getExistingTimestamp('contacts', id, context.profileId, 'updatedAt');
  const incomingUpdatedAt = incomingTimestamp(payload, operation.createdAt, 'updatedAt');

  if (operation.action === 'delete') {
    if (!shouldApplyIncomingChange(existingUpdatedAt, operation.createdAt)) {
      return { status: 'skipped', reason: 'stale contact delete' };
    }
    db.prepare("DELETE FROM contacts WHERE id = ? AND profileId = ?").run(id, context.profileId);
    return { status: 'applied' };
  }

  if (operation.action === 'update') {
    if (!payload || typeof payload.name !== 'string' || !payload.name.trim()) {
      return { status: 'skipped', reason: 'missing contact update payload' };
    }
    if (!shouldApplyIncomingChange(existingUpdatedAt, incomingUpdatedAt)) {
      return { status: 'skipped', reason: 'stale contact update' };
    }

    const updates = {
      ...payload,
      name: payload.name.trim(),
    };

    const built = buildUpdateClause(CONTACT_UPDATABLE_COLUMNS, updates);
    if (!built) return { status: 'skipped', reason: 'no supported contact updates' };

    db.prepare(`UPDATE contacts SET ${built.setClause}, updatedAt = ? WHERE id = ? AND profileId = ?`)
      .run(...built.values, incomingUpdatedAt, id, context.profileId);
    return { status: 'applied' };
  }

  if (operation.action === 'create') {
    if (!payload || typeof payload.name !== 'string' || !payload.name.trim()) {
      return { status: 'skipped', reason: 'missing contact create payload' };
    }
    db.prepare(`
      INSERT OR IGNORE INTO contacts (id, userId, profileId, name, friendProfileId, secret, updatedAt)
      VALUES (?, ?, ?, ?, ?, ?, ?)
    `).run(
      id,
      context.accountId,
      context.profileId,
      payload.name.trim(),
      nullableString(payload.friendProfileId) ?? nullableString(payload.profileId),
      nullableString(payload.secret),
      incomingUpdatedAt,
    );
    return { status: 'applied' };
  }

  return { status: 'skipped', reason: `unsupported contact action ${operation.action}` };
}

function stableEntityId(operation: ApplySyncOperationInput, payload: Record<string, unknown> | null): string | null {
  return operation.entityId || nullableString(payload?.id) || (operation.action === 'create' ? operation.operationId : null);
}

function objectPayload(payload: unknown): Record<string, unknown> | null {
  return payload && typeof payload === 'object' && !Array.isArray(payload)
    ? payload as Record<string, unknown>
    : null;
}

function normalizeShowPayload(payload: Record<string, unknown>): Record<string, unknown> {
  return {
    ...payload,
    tmdbData: normalizeJsonText(payload.tmdbData),
  };
}

function normalizeJsonText(value: unknown): string | null {
  if (value == null || value === '') return null;
  return typeof value === 'string' ? value : JSON.stringify(value);
}

function incomingTimestamp(
  payload: Record<string, unknown> | null,
  fallback: string,
  key: 'updatedAt',
): string {
  const payloadTimestamp = nullableString(payload?.[key]);
  return payloadTimestamp || fallback;
}

function shouldApplyIncomingChange(existingTimestamp: string | null, incomingTimestampValue: string): boolean {
  if (!existingTimestamp) return true;

  const existing = Date.parse(existingTimestamp);
  const incoming = Date.parse(incomingTimestampValue);
  if (Number.isNaN(existing) || Number.isNaN(incoming)) {
    return true;
  }

  return incoming >= existing;
}

function getExistingTimestamp(
  table: 'shows' | 'sources' | 'recommendations' | 'contacts',
  id: string,
  profileId: string,
  column: 'updatedAt',
): string | null {
  const row = db.prepare(`SELECT ${column} FROM ${table} WHERE id = ? AND profileId = ?`)
    .get(id, profileId) as Record<string, unknown> | undefined;
  return nullableString(row?.[column]);
}

function nullableString(value: unknown): string | null {
  return typeof value === 'string' && value.length > 0 ? value : null;
}

function nullableNumber(value: unknown): number | null {
  return typeof value === 'number' && Number.isFinite(value) ? value : null;
}
