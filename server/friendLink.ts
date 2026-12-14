/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// A friend's link to the profile it names. No profile is its own friend:
// the contact routes refuse that link, and every other path that writes a
// friend (sync, both restores) keeps the friend by name alone, as the
// migration that cleaned up such friends did.

/** The friend's profile id as sent: trimmed, or null when absent or blank. */
export function readFriendProfileId(value: unknown): string | null {
  return typeof value === "string" && value.trim() ? value.trim() : null;
}

/**
 * The profile id to store on a friend owned by `ownerProfileId`: null when
 * absent, blank, or the owner's own.
 */
export function friendProfileIdFor(ownerProfileId: string | null, value: unknown): string | null {
  const id = readFriendProfileId(value);
  return id === ownerProfileId ? null : id;
}
