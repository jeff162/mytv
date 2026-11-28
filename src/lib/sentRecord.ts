/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// The sent record ("I sent this friend this show") as the Friends share
// step reads it: which of the picked shows a tagged friend already got.
// Mirrored by `sent_record.dart` in the Flutter client and held to the
// same results by test/fixtures/sent-summary.json.

import { isSameTitle, type TitleKey } from "./titleIdentity";

export interface SentRecord extends TitleKey {
  friendProfileId: string;
}

export function wasSentToFriend(
  show: TitleKey,
  sent: SentRecord[],
  friendProfileId: string,
): boolean {
  return sent.some((row) => row.friendProfileId === friendProfileId && isSameTitle(row, show));
}

// How many of `shows` were sent to the friend before, each show counted
// once however many times it went.
export function countSentToFriend(
  shows: TitleKey[],
  sent: SentRecord[],
  friendProfileId: string,
): number {
  return shows.filter((show) => wasSentToFriend(show, sent, friendProfileId)).length;
}

// The line under a tagged friend, or null when none of the picked shows
// went to them before. Every show a repeat is the case worth a warning:
// the friend would open the code and find nothing new.
export function sentSummary(friendName: string, sentCount: number, total: number): string | null {
  if (sentCount === 0) return null;
  if (sentCount >= total) return `${friendName} already got all of these from you`;
  return `${sentCount} of ${total} already sent to ${friendName}`;
}
