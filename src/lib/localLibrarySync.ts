/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import { api } from './api';
import { createLocalEntityId, getDeviceId, type SyncAction, type SyncEntityType, type SyncOperation } from './syncOperations';
import type {
  Contact,
  ContactInput,
  Recommendation,
  RecommendationInput,
  Show,
  ShowInput,
  ShowUpdate,
  Source,
  SourceInput,
  SourceUpdate,
} from './types';

interface LocalLibrarySnapshot {
  shows: Show[];
  sources: Source[];
  recommendations: Recommendation[];
  contacts: Contact[];
}

const LOCAL_LIBRARY_PREFIX = 'mytv_local_library_';
const LOCAL_OPS_PREFIX = 'mytv_local_ops_';
const LOCAL_CURSOR_PREFIX = 'mytv_local_cursor_';
const LOCAL_LIBRARY_SEEDED_PREFIX = 'mytv_local_library_seeded_';
const LOCAL_SOCIAL_SEEDED_PREFIX = 'mytv_local_social_seeded_';

function libraryKey(profileId: string): string {
  return `${LOCAL_LIBRARY_PREFIX}${profileId}`;
}

function opsKey(profileId: string): string {
  return `${LOCAL_OPS_PREFIX}${profileId}`;
}

function cursorKey(profileId: string): string {
  return `${LOCAL_CURSOR_PREFIX}${profileId}`;
}

function librarySeededKey(profileId: string): string {
  return `${LOCAL_LIBRARY_SEEDED_PREFIX}${profileId}`;
}

function socialSeededKey(profileId: string): string {
  return `${LOCAL_SOCIAL_SEEDED_PREFIX}${profileId}`;
}

function readJson<T>(raw: string | null, fallback: T): T {
  if (!raw) return fallback;
  try {
    return JSON.parse(raw) as T;
  } catch {
    return fallback;
  }
}

function createOperationId(): string {
  if (typeof crypto !== 'undefined' && typeof crypto.randomUUID === 'function') {
    return crypto.randomUUID();
  }
  return `op-${Date.now()}-${Math.random().toString(16).slice(2)}`;
}

function methodFromAction(action: SyncAction): string {
  switch (action) {
    case 'create':
      return 'POST';
    case 'update':
      return 'PATCH';
    case 'delete':
      return 'DELETE';
    default:
      return 'POST';
  }
}

function buildOperation(
  profileId: string,
  entityType: SyncEntityType,
  action: SyncAction,
  entityId: string | null,
  payload: unknown,
): SyncOperation {
  return {
    operationId: createOperationId(),
    deviceId: getDeviceId(),
    profileId,
    entityType,
    entityId,
    action,
    payload,
    createdAt: new Date().toISOString(),
    appliedAt: null,
    request: {
      method: methodFromAction(action),
      url: `/local/${entityType}`,
    },
  };
}

function normalizeShow(input: ShowInput): Show {
  const now = new Date().toISOString();
  return {
    id: input.id || createLocalEntityId('show'),
    title: input.title,
    service: input.service ?? null,
    tmdbId: input.tmdbId ?? null,
    currentSeason: input.currentSeason ?? 1,
    currentEpisode: input.currentEpisode ?? 0,
    status: input.status ?? 'watching',
    posterUrl: input.posterUrl ?? null,
    nextEpisodeReleaseDate: input.nextEpisodeReleaseDate ?? null,
    lastAiredDate: input.lastAiredDate ?? null,
    totalSeasons: input.totalSeasons ?? null,
    totalEpisodes: input.totalEpisodes ?? null,
    tmdbData: input.tmdbData ?? null,
    isArchived: input.isArchived ?? 0,
    lastAcknowledgedEpisode: input.lastAcknowledgedEpisode ?? null,
    rating: input.rating ?? null,
    comments: input.comments ?? null,
    lastWatchedAt: null,
    createdAt: now,
    updatedAt: now,
  };
}

function normalizeSource(input: SourceInput): Source {
  const now = new Date().toISOString();
  return {
    id: input.id || createLocalEntityId('source'),
    name: input.name,
    type: input.type,
    isActive: input.isActive ?? 1,
    networkName: input.networkName ?? null,
    aliasForSourceId: input.aliasForSourceId ?? null,
    providedBySourceId: input.providedBySourceId ?? null,
    suspendedAt: input.suspendedAt ?? null,
    updatedAt: now,
  };
}

function normalizeRecommendation(input: RecommendationInput): Recommendation {
  return {
    id: input.id || createLocalEntityId('recommendation'),
    title: input.title,
    recommender: input.recommender ?? null,
    notes: input.notes ?? null,
    service: input.service ?? null,
    tmdbId: input.tmdbId ?? null,
    posterUrl: input.posterUrl ?? null,
    createdAt: new Date().toISOString(),
  };
}

function normalizeContact(input: ContactInput): Contact {
  return {
    id: input.id || createLocalEntityId('contact'),
    name: input.name,
    friendProfileId: input.friendProfileId ?? null,
    secret: input.secret ?? null,
    updatedAt: new Date().toISOString(),
  };
}

function readSnapshot(profileId: string): LocalLibrarySnapshot {
  return readJson<LocalLibrarySnapshot>(localStorage.getItem(libraryKey(profileId)), {
    shows: [],
    sources: [],
    recommendations: [],
    contacts: [],
  });
}

function writeSnapshot(profileId: string, snapshot: LocalLibrarySnapshot) {
  localStorage.setItem(libraryKey(profileId), JSON.stringify(snapshot));
}

function readQueuedOperations(profileId: string): SyncOperation[] {
  return readJson<SyncOperation[]>(localStorage.getItem(opsKey(profileId)), []);
}

function writeQueuedOperations(profileId: string, operations: SyncOperation[]) {
  localStorage.setItem(opsKey(profileId), JSON.stringify(operations));
}

function queueOperation(profileId: string, operation: SyncOperation) {
  const queue = readQueuedOperations(profileId);
  queue.push(operation);
  writeQueuedOperations(profileId, queue);
}

function readCursor(profileId: string): number {
  const raw = localStorage.getItem(cursorKey(profileId));
  const parsed = raw ? Number.parseInt(raw, 10) : 0;
  return Number.isFinite(parsed) && parsed >= 0 ? parsed : 0;
}

function writeCursor(profileId: string, cursor: number) {
  localStorage.setItem(cursorKey(profileId), String(Math.max(0, cursor)));
}

function isLibrarySeeded(profileId: string): boolean {
  return localStorage.getItem(librarySeededKey(profileId)) === '1';
}

function markLibrarySeeded(profileId: string) {
  localStorage.setItem(librarySeededKey(profileId), '1');
}

function isSocialSeeded(profileId: string): boolean {
  return localStorage.getItem(socialSeededKey(profileId)) === '1';
}

function markSocialSeeded(profileId: string) {
  localStorage.setItem(socialSeededKey(profileId), '1');
}

function applyShowOperation(shows: Show[], operation: SyncOperation): Show[] {
  if (!operation.entityId) return shows;
  if (operation.action === 'delete') {
    return shows.filter((show) => show.id !== operation.entityId);
  }

  if (operation.action === 'create') {
    const payload = operation.payload;
    if (!payload || typeof payload !== 'object') return shows;
    const next = payload as Show;
    const existing = shows.find((show) => show.id === operation.entityId);
    if (existing) {
      return shows.map((show) => (show.id === operation.entityId ? { ...show, ...next } : show));
    }
    return [...shows, { ...next, id: operation.entityId }];
  }

  if (operation.action === 'update') {
    const payload = operation.payload;
    if (!payload || typeof payload !== 'object') return shows;
    return shows.map((show) => (show.id === operation.entityId ? { ...show, ...(payload as ShowUpdate) } : show));
  }

  return shows;
}

function applySourceOperation(sources: Source[], operation: SyncOperation): Source[] {
  if (!operation.entityId) return sources;
  if (operation.action === 'delete') {
    return sources.filter((source) => source.id !== operation.entityId);
  }

  if (operation.action === 'create') {
    const payload = operation.payload;
    if (!payload || typeof payload !== 'object') return sources;
    const next = payload as Source;
    const existing = sources.find((source) => source.id === operation.entityId);
    if (existing) {
      return sources.map((source) => (source.id === operation.entityId ? { ...source, ...next } : source));
    }
    return [...sources, { ...next, id: operation.entityId }];
  }

  if (operation.action === 'update') {
    const payload = operation.payload;
    if (!payload || typeof payload !== 'object') return sources;
    return sources.map((source) => (source.id === operation.entityId ? { ...source, ...(payload as SourceUpdate) } : source));
  }

  return sources;
}

function applyRecommendationOperation(recommendations: Recommendation[], operation: SyncOperation): Recommendation[] {
  if (!operation.entityId) return recommendations;
  if (operation.action === 'delete') {
    return recommendations.filter((recommendation) => recommendation.id !== operation.entityId);
  }

  if (operation.action === 'create') {
    const payload = operation.payload;
    if (!payload || typeof payload !== 'object') return recommendations;
    const next = payload as Recommendation;
    const existing = recommendations.find((recommendation) => recommendation.id === operation.entityId);
    if (existing) {
      return recommendations.map((recommendation) => (
        recommendation.id === operation.entityId ? { ...recommendation, ...next } : recommendation
      ));
    }
    return [...recommendations, { ...next, id: operation.entityId }];
  }

  return recommendations;
}

function applyContactOperation(contacts: Contact[], operation: SyncOperation): Contact[] {
  if (!operation.entityId) return contacts;
  if (operation.action === 'delete') {
    return contacts.filter((contact) => contact.id !== operation.entityId);
  }

  if (operation.action === 'create') {
    const payload = operation.payload;
    if (!payload || typeof payload !== 'object') return contacts;
    const next = payload as Contact;
    const existing = contacts.find((contact) => contact.id === operation.entityId);
    if (existing) {
      return contacts.map((contact) => (contact.id === operation.entityId ? { ...contact, ...next } : contact));
    }
    return [...contacts, { ...next, id: operation.entityId }];
  }

  if (operation.action === 'update') {
    const payload = operation.payload;
    if (!payload || typeof payload !== 'object') return contacts;
    return contacts.map((contact) => (contact.id === operation.entityId ? { ...contact, ...payload as { name?: string } } : contact));
  }

  return contacts;
}

function applyOperation(snapshot: LocalLibrarySnapshot, operation: SyncOperation): LocalLibrarySnapshot {
  if (operation.entityType === 'show') {
    return { ...snapshot, shows: applyShowOperation(snapshot.shows, operation) };
  }
  if (operation.entityType === 'source') {
    return { ...snapshot, sources: applySourceOperation(snapshot.sources, operation) };
  }
  if (operation.entityType === 'recommendation') {
    return { ...snapshot, recommendations: applyRecommendationOperation(snapshot.recommendations, operation) };
  }
  if (operation.entityType === 'contact') {
    return { ...snapshot, contacts: applyContactOperation(snapshot.contacts, operation) };
  }
  return snapshot;
}

function applyOperations(profileId: string, operations: SyncOperation[]): LocalLibrarySnapshot {
  const start = readSnapshot(profileId);
  const next = operations.reduce((acc, operation) => applyOperation(acc, operation), start);
  writeSnapshot(profileId, next);
  return next;
}

export function getLocalLibrarySnapshot(profileId: string): LocalLibrarySnapshot {
  return readSnapshot(profileId);
}

export async function ensureLocalLibrarySeeded(
  profileId: string,
  seedFromServer: () => Promise<Pick<LocalLibrarySnapshot, 'shows' | 'sources'>>,
): Promise<LocalLibrarySnapshot> {
  const current = readSnapshot(profileId);
  if (isLibrarySeeded(profileId)) return current;

  try {
    const seeded = await seedFromServer();
    const merged = {
      ...current,
      shows: Array.isArray(seeded.shows) ? seeded.shows : [],
      sources: Array.isArray(seeded.sources) ? seeded.sources : [],
    };
    writeSnapshot(profileId, merged);
    markLibrarySeeded(profileId);
    return merged;
  } catch {
    markLibrarySeeded(profileId);
    return current;
  }
}

export async function ensureLocalSocialSeeded(
  profileId: string,
  seedFromServer: () => Promise<Pick<LocalLibrarySnapshot, 'recommendations' | 'contacts'>>,
): Promise<LocalLibrarySnapshot> {
  const current = readSnapshot(profileId);
  if (isSocialSeeded(profileId)) return current;

  try {
    const seeded = await seedFromServer();
    const merged = {
      ...current,
      recommendations: Array.isArray(seeded.recommendations) ? seeded.recommendations : [],
      contacts: Array.isArray(seeded.contacts) ? seeded.contacts : [],
    };
    writeSnapshot(profileId, merged);
    markSocialSeeded(profileId);
    return merged;
  } catch {
    markSocialSeeded(profileId);
    return current;
  }
}

export function addLocalShow(profileId: string, input: ShowInput): Show {
  const show = normalizeShow(input);
  const operation = buildOperation(profileId, 'show', 'create', show.id, show);
  const snapshot = readSnapshot(profileId);
  writeSnapshot(profileId, { ...snapshot, shows: [...snapshot.shows, show] });
  queueOperation(profileId, operation);
  return show;
}

export function updateLocalShow(profileId: string, id: string, updates: ShowUpdate) {
  const operation = buildOperation(profileId, 'show', 'update', id, updates);
  const snapshot = readSnapshot(profileId);
  writeSnapshot(profileId, {
    ...snapshot,
    shows: snapshot.shows.map((show) => (show.id === id ? { ...show, ...updates } : show)),
  });
  queueOperation(profileId, operation);
}

export function deleteLocalShow(profileId: string, id: string) {
  const operation = buildOperation(profileId, 'show', 'delete', id, null);
  const snapshot = readSnapshot(profileId);
  writeSnapshot(profileId, {
    ...snapshot,
    shows: snapshot.shows.filter((show) => show.id !== id),
  });
  queueOperation(profileId, operation);
}

export function addLocalSource(profileId: string, input: SourceInput): Source {
  const source = normalizeSource(input);
  const operation = buildOperation(profileId, 'source', 'create', source.id, source);
  const snapshot = readSnapshot(profileId);
  writeSnapshot(profileId, { ...snapshot, sources: [...snapshot.sources, source] });
  queueOperation(profileId, operation);
  return source;
}

export function updateLocalSource(profileId: string, id: string, updates: SourceUpdate) {
  const operation = buildOperation(profileId, 'source', 'update', id, updates);
  const snapshot = readSnapshot(profileId);
  writeSnapshot(profileId, {
    ...snapshot,
    sources: snapshot.sources.map((source) => (source.id === id ? { ...source, ...updates } : source)),
  });
  queueOperation(profileId, operation);
}

export function deleteLocalSource(profileId: string, id: string) {
  const operation = buildOperation(profileId, 'source', 'delete', id, null);
  const snapshot = readSnapshot(profileId);
  writeSnapshot(profileId, {
    ...snapshot,
    sources: snapshot.sources.filter((source) => source.id !== id),
  });
  queueOperation(profileId, operation);
}

export function getLocalSocialSnapshot(profileId: string): Pick<LocalLibrarySnapshot, 'recommendations' | 'contacts'> {
  const snapshot = readSnapshot(profileId);
  return {
    recommendations: snapshot.recommendations,
    contacts: snapshot.contacts,
  };
}

export function addLocalRecommendation(profileId: string, input: RecommendationInput): Recommendation {
  const recommendation = normalizeRecommendation(input);
  const operation = buildOperation(profileId, 'recommendation', 'create', recommendation.id, recommendation);
  const snapshot = readSnapshot(profileId);
  writeSnapshot(profileId, { ...snapshot, recommendations: [...snapshot.recommendations, recommendation] });
  queueOperation(profileId, operation);
  return recommendation;
}

export function deleteLocalRecommendation(profileId: string, id: string) {
  const operation = buildOperation(profileId, 'recommendation', 'delete', id, null);
  const snapshot = readSnapshot(profileId);
  writeSnapshot(profileId, {
    ...snapshot,
    recommendations: snapshot.recommendations.filter((recommendation) => recommendation.id !== id),
  });
  queueOperation(profileId, operation);
}

export function addLocalContact(profileId: string, input: ContactInput): Contact {
  const contact = normalizeContact(input);
  const operation = buildOperation(profileId, 'contact', 'create', contact.id, contact);
  const snapshot = readSnapshot(profileId);
  writeSnapshot(profileId, { ...snapshot, contacts: [...snapshot.contacts, contact] });
  queueOperation(profileId, operation);
  return contact;
}

export function updateLocalContact(profileId: string, id: string, updates: { name: string }) {
  const operation = buildOperation(profileId, 'contact', 'update', id, updates);
  const snapshot = readSnapshot(profileId);
  writeSnapshot(profileId, {
    ...snapshot,
    contacts: snapshot.contacts.map((contact) => (contact.id === id ? { ...contact, ...updates } : contact)),
  });
  queueOperation(profileId, operation);
}

export function deleteLocalContact(profileId: string, id: string) {
  const operation = buildOperation(profileId, 'contact', 'delete', id, null);
  const snapshot = readSnapshot(profileId);
  writeSnapshot(profileId, {
    ...snapshot,
    contacts: snapshot.contacts.filter((contact) => contact.id !== id),
  });
  queueOperation(profileId, operation);
}

export function acceptLocalRecommendation(profileId: string, id: string): string | null {
  const snapshot = readSnapshot(profileId);
  const recommendation = snapshot.recommendations.find((rec) => rec.id === id);
  if (!recommendation) return null;

  const showId = createLocalEntityId('show');
  const show = normalizeShow({
    id: showId,
    title: recommendation.title,
    service: recommendation.service,
    tmdbId: recommendation.tmdbId,
    posterUrl: recommendation.posterUrl,
    status: 'watching',
    currentSeason: 1,
    currentEpisode: 0,
    isArchived: 0,
  });

  const createShowOp = buildOperation(profileId, 'show', 'create', show.id, show);
  const deleteRecommendationOp = buildOperation(profileId, 'recommendation', 'delete', recommendation.id, null);

  writeSnapshot(profileId, {
    ...snapshot,
    shows: [...snapshot.shows, show],
    recommendations: snapshot.recommendations.filter((rec) => rec.id !== id),
  });

  queueOperation(profileId, createShowOp);
  queueOperation(profileId, deleteRecommendationOp);
  return show.id;
}

export async function syncLocalLibrary(profileId: string): Promise<{ changed: boolean }> {
  const queued = readQueuedOperations(profileId);
  if (queued.length > 0) {
    const pushResult = await api.pushSyncOperations(queued as SyncOperation[]) as any;
    if (pushResult?.offline) {
      return { changed: false };
    }
    writeQueuedOperations(profileId, []);
  }

  let changed = false;
  let cursor = readCursor(profileId);

  // Drain at most a few pages per sync attempt to keep UI responsive.
  for (let page = 0; page < 5; page++) {
    const pulled = await api.pullSyncOperations({
      since: cursor,
      useDeviceCursor: true,
      excludeDeviceId: getDeviceId(),
      limit: 500,
    }) as any;

    if (!pulled || pulled.offline || !Array.isArray(pulled.operations)) {
      break;
    }

    if (pulled.operations.length > 0) {
      applyOperations(profileId, pulled.operations as SyncOperation[]);
      changed = true;
    }

    const nextCursor = typeof pulled.cursor === 'number' ? pulled.cursor : cursor;
    cursor = Math.max(cursor, nextCursor);
    writeCursor(profileId, cursor);

    if (!pulled.hasMore) break;
  }

  return { changed };
}
