/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Every stored or transmitted instant is an integer of UTC epoch
// milliseconds, so comparing and sorting need no care about time zones or text
// format. Calendar dates such as
// `lastAiredDate` stay `YYYY-MM-DD` text and are not covered here.

// Payload fields that carry instants. Sync push rejects an operation
// whose value for any of these is present but not epoch milliseconds,
// so a client still sending ISO text fails loudly instead of storing
// a value later comparisons would misread.
export const TIMESTAMP_FIELDS = [
  "createdAt",
  "updatedAt",
  "lastWatchedAt",
  "suspendedAt",
  "receivedAt",
  "sentAt",
  "deletedAt",
] as const;

export function isEpochMs(value: unknown): value is number {
  return typeof value === "number" && Number.isSafeInteger(value) && value >= 0;
}

// The first timestamp field in `payload` holding something other than
// null or epoch milliseconds, or null when they are all valid.
export function findInvalidTimestampField(payload: Record<string, unknown>): string | null {
  for (const field of TIMESTAMP_FIELDS) {
    const value = payload[field];
    if (value !== undefined && value !== null && !isEpochMs(value)) return field;
  }
  return null;
}
