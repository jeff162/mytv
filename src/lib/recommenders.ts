/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Who recommended a show or a recommendation: one row per parent and
// person, linked to a friend (contact) when the person is one, and synced
// as the `recommender` entity (see _Recommenders_ in docs/architecture.md).
// Flutter has the same rules (`recommender_rows.dart`), held to the same
// ids by test/fixtures/recommender-ids.json.

export type RecommenderParentKind = "show" | "recommendation";

export function isRecommenderParentKind(value: unknown): value is RecommenderParentKind {
  return value === "show" || value === "recommendation";
}

export interface RecommenderRow {
  id: string;
  profileId: string;
  parentKind: RecommenderParentKind;
  parentId: string;
  contactId: string | null;
  name: string;
  createdAt: number;
}

/**
 * A row's id, derived from what it says rather than random, so two devices
 * that both add Alice to a show make the same row rather than two: the
 * parent plus the friend's id, or the name ignoring case and surrounding
 * spaces when the person is not a friend. A row keeps its id when its
 * friend is deleted and only the name is left.
 */
export function recommenderId(
  parentKind: RecommenderParentKind,
  parentId: string,
  contactId: string | null,
  name: string,
): string {
  return contactId
    ? `${parentKind}:${parentId}:contact:${contactId}`
    : `${parentKind}:${parentId}:name:${name.trim().toLowerCase()}`;
}
