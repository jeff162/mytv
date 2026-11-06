/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import type { SourceRow } from "./db/types";

interface SourceLinkUpdates {
  aliasForSourceId?: string | null;
  providedBySourceId?: string | null;
}

function normalizeLink(value: unknown): string | null | undefined {
  if (value === undefined) return undefined;
  if (value == null) return null;
  const trimmed = String(value).trim();
  return trimmed ? trimmed : null;
}

export function normalizeSourceLinks<T extends SourceLinkUpdates>(updates: T): T {
  const normalized = { ...updates };
  if ("aliasForSourceId" in normalized)
    normalized.aliasForSourceId = normalizeLink(normalized.aliasForSourceId);
  if ("providedBySourceId" in normalized)
    normalized.providedBySourceId = normalizeLink(normalized.providedBySourceId);
  if (normalized.aliasForSourceId) normalized.providedBySourceId = null;
  return normalized;
}

export function validateSourceLinks(
  currentId: string,
  rows: SourceRow[],
  updates: SourceLinkUpdates,
): string | null {
  const sourceMap = new Map(rows.map((row) => [row.id, row]));
  const current = sourceMap.get(currentId);
  if (!current) return "Source not found.";

  const aliasForSourceId = normalizeLink(updates.aliasForSourceId) ?? current.aliasForSourceId;
  const providedBySourceId =
    normalizeLink(updates.providedBySourceId) ?? current.providedBySourceId;

  if (aliasForSourceId && aliasForSourceId === currentId) return "A source cannot alias itself.";
  if (providedBySourceId && providedBySourceId === currentId)
    return "A source cannot provide itself.";
  if (aliasForSourceId && !sourceMap.has(aliasForSourceId))
    return "The linked source for same as no longer exists.";
  if (providedBySourceId && !sourceMap.has(providedBySourceId))
    return "The linked provider no longer exists.";

  const nextMap = new Map(sourceMap);
  nextMap.set(currentId, {
    ...current,
    aliasForSourceId: aliasForSourceId ?? null,
    providedBySourceId: aliasForSourceId ? null : (providedBySourceId ?? null),
  });

  const visited = new Set<string>();
  const visiting = new Set<string>();

  const walk = (id: string): boolean => {
    if (visiting.has(id)) return true;
    if (visited.has(id)) return false;
    visiting.add(id);
    const row = nextMap.get(id);
    if (!row) {
      visiting.delete(id);
      visited.add(id);
      return false;
    }

    const nextIds = row.aliasForSourceId
      ? [row.aliasForSourceId]
      : row.providedBySourceId
        ? [row.providedBySourceId]
        : [];

    for (const nextId of nextIds) {
      if (walk(nextId)) return true;
    }

    visiting.delete(id);
    visited.add(id);
    return false;
  };

  return walk(currentId) ? "That relationship would create a source loop." : null;
}
