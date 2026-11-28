/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// The sent record ("I sent this friend this show"), written when the web
// app's user copies a Friends share code after tagging friends. Rows are
// only ever created and sync as the `sent` entity; see _Avoiding repeat
// sends_ in docs/architecture.md. Flutter writes its own rows on the
// device (`sent_record.dart`).

import crypto from "crypto";
import { db } from "../db";
import type { MediaType } from "../../src/lib/titleIdentity";
import { recordServerSyncOperation } from "./syncLog";

/** A row as devices and the web receive it. */
export interface SentPayload {
  id: string;
  profileId: string;
  friendProfileId: string;
  mediaType: MediaType;
  tmdbId: number | null;
  title: string;
  sentAt: number;
}

export interface RecordSentSharesInput {
  accountId: string;
  profileId: string;
  shows: Array<{ title: string; mediaType: MediaType; tmdbId: number | null }>;
  friendProfileIds: string[];
  requestMethod: string;
  requestUrl: string;
}

/**
 * Records one row per show per friend and logs each for device sync.
 * Returns the rows. Call it inside a transaction.
 */
export function recordSentShares(input: RecordSentSharesInput): SentPayload[] {
  const insert = db.prepare(`
    INSERT INTO sent_recommendations (id, userId, profileId, friendProfileId, mediaType, tmdbId, title, sentAt)
    VALUES (?, ?, ?, ?, ?, ?, ?, ?)
  `);
  const sentAt = Date.now();
  const rows: SentPayload[] = [];
  for (const friendProfileId of new Set(input.friendProfileIds)) {
    for (const show of input.shows) {
      const row: SentPayload = {
        id: crypto.randomUUID(),
        profileId: input.profileId,
        friendProfileId,
        mediaType: show.mediaType,
        tmdbId: show.tmdbId,
        title: show.title,
        sentAt,
      };
      insert.run(
        row.id,
        input.accountId,
        row.profileId,
        row.friendProfileId,
        row.mediaType,
        row.tmdbId,
        row.title,
        row.sentAt,
      );
      recordServerSyncOperation({
        accountId: input.accountId,
        profileId: input.profileId,
        entityType: "sent",
        entityId: row.id,
        action: "create",
        payload: { ...row },
        requestMethod: input.requestMethod,
        requestUrl: input.requestUrl,
      });
      rows.push(row);
    }
  }
  return rows;
}
