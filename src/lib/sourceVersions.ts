/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import type { Source } from "./types";

// A source's fields fall into three groups, each with its own version, so
// edits of different groups made in different places both stand. An edit
// carries the version of each group it changes as its client last saw it
// (`baseVersions`), and one whose base is no longer the server's is refused:
// the group changed elsewhere since, and the user decides (ADR-022). Sync push
// and PATCH /api/sources/:id share this, so a stale edit gets the same answer
// from either. An edit without a base for a group it changes is
// from an older client and is not judged here.

export const SOURCE_VERSION_GROUPS = {
  availability: { fields: ["isActive", "suspendedAt"], column: "availabilityVersion" },
  details: { fields: ["name", "type", "networkName"], column: "detailsVersion" },
  relationships: {
    fields: ["aliasForSourceId", "providedBySourceId"],
    column: "relationshipVersion",
  },
} as const;

export type SourceVersionGroup = keyof typeof SOURCE_VERSION_GROUPS;
export type SourceVersionColumn = (typeof SOURCE_VERSION_GROUPS)[SourceVersionGroup]["column"];
export type SourceBaseVersions = Record<SourceVersionGroup, number | null>;

const GROUPS = Object.keys(SOURCE_VERSION_GROUPS) as SourceVersionGroup[];

// The refusal for each group, which devices match (COLLISION_REASONS in
// server/routes/sync.ts) and the web's offline replay reads.
export const STALE_SOURCE_VERSION: Record<SourceVersionGroup, string> = {
  availability: "stale source availability version",
  details: "stale source details version",
  relationships: "stale source relationship version",
};

export function readSourceBaseVersions(value: unknown): SourceBaseVersions {
  const raw = value && typeof value === "object" ? (value as Record<string, unknown>) : {};
  const read = (key: string) =>
    typeof raw[key] === "number" && Number.isFinite(raw[key]) ? (raw[key] as number) : null;
  return {
    availability: read("availability"),
    details: read("details"),
    relationships: read("relationships"),
  };
}

export function changedSourceGroups(updates: Record<string, unknown>): SourceVersionGroup[] {
  return GROUPS.filter((group) =>
    SOURCE_VERSION_GROUPS[group].fields.some((field) => Object.hasOwn(updates, field)),
  );
}

// [updates] without the groups changed elsewhere since that already hold what
// it would write, such as a source suspended on two devices: those are not a
// conflict, and writing them again would change nothing but the version.
// Flutter drops them the same way before it sends (`checkQueuedChange`).
export function withoutSourceChangesAlreadyMade<T extends Record<string, unknown>>(
  updates: T,
  base: SourceBaseVersions,
  existing: Record<SourceVersionColumn, number> | null | undefined,
): T {
  if (!existing) return updates;
  const held = existing as unknown as Record<string, unknown>;
  const trimmed: Record<string, unknown> = { ...updates };
  for (const group of changedSourceGroups(updates)) {
    const { fields, column } = SOURCE_VERSION_GROUPS[group];
    if (base[group] == null || base[group] === existing[column]) continue;
    const sent = fields.filter((field) => Object.hasOwn(updates, field));
    if (sent.every((field) => sameSourceValue(field, updates[field], held[field]))) {
      for (const field of sent) delete trimmed[field];
    }
  }
  return trimmed as T;
}

// Two suspensions are the same outcome whenever each began, so the server
// keeps the date it has, when the source was first suspended.
function sameSourceValue(field: string, sent: unknown, held: unknown): boolean {
  if (field === "suspendedAt") return (sent == null) === (held == null);
  if (field === "isActive") return Boolean(sent) === Boolean(held);
  return (sent ?? null) === (held ?? null);
}

// The first group the edit changes whose base is no longer the server's, or
// null when none is.
export function staleSourceGroup(
  updates: Record<string, unknown>,
  base: SourceBaseVersions,
  existing: Record<SourceVersionColumn, number> | null | undefined,
): SourceVersionGroup | null {
  if (!existing) return null;
  return (
    changedSourceGroups(updates).find(
      (group) =>
        base[group] != null && base[group] !== existing[SOURCE_VERSION_GROUPS[group].column],
    ) ?? null
  );
}

// True when the edit changes a group without saying which version it saw.
export function changesUnversionedSourceGroup(
  updates: Record<string, unknown>,
  base: SourceBaseVersions,
): boolean {
  return changedSourceGroups(updates).some((group) => base[group] == null);
}

// A web edit of [seen], the source as its user saw it: only the fields that
// differ, with the version of each group they are in, and the row as the
// server will leave it, whose versions are the next edit's base.
export function sourceEdit(
  seen: Source,
  changes: Partial<Source>,
): { updates: Partial<Source>; baseVersions: Partial<SourceBaseVersions>; after: Source } {
  const updates = Object.fromEntries(
    Object.entries(changes).filter(
      ([field, value]) => (seen[field as keyof Source] ?? null) !== (value ?? null),
    ),
  ) as Partial<Source>;
  const baseVersions: Partial<SourceBaseVersions> = {};
  const after: Source = { ...seen, ...updates };
  for (const group of changedSourceGroups(updates)) {
    const column = SOURCE_VERSION_GROUPS[group].column;
    const version = seen[column];
    if (version == null) continue;
    baseVersions[group] = version;
    after[column] = version + 1;
  }
  return { updates, baseVersions, after };
}
