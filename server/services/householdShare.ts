/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Sending shows to other household profiles (`POST /api/share/send-local`
// and its check, `POST /api/share/household-check`). A recipient who
// already has a show is left out of its send, and the sender sees which
// shows those are before sending; see _Avoiding repeat sends_ in
// docs/architecture.md.

import { db } from "../db";
import type { PendingRecommendationRow, ShowRow } from "../db/types";
import { isSameShow } from "../../src/lib/sentRecord";
import { findExistingMatch } from "./shareImport";

export type SenderShow = Pick<ShowRow, "id" | "title" | "service" | "tmdbId" | "posterUrl">;

/**
 * The shows a household send names, in the order sent, as they are on the
 * sender's profile now. Shows the sender has deleted since are left out.
 */
export function senderShows(pending: PendingRecommendationRow): SenderShow[] {
  const showIds: string[] = JSON.parse(pending.recommendationIds);
  const findShow = db.prepare(
    "SELECT id, title, service, tmdbId, posterUrl FROM shows WHERE id = ? AND profileId = ?",
  );
  return showIds
    .map((showId) => findShow.get(showId, pending.senderProfileId) as SenderShow | undefined)
    .filter((show): show is SenderShow => show != null);
}

/**
 * Whether a household member already has a show: in their library
 * (archived included) or recommendations, as accept skips it for
 * (`findExistingMatch`), or in a send still waiting in their inbox. The
 * sender's marks and the send's filtering both use this, so what is marked
 * is what is left out.
 */
export function recipientHasShow(
  recipientProfileId: string,
  show: Pick<SenderShow, "title" | "tmdbId">,
): boolean {
  if (findExistingMatch(recipientProfileId, show)) return true;
  const waiting = db
    .prepare("SELECT * FROM pending_recommendations WHERE recipientProfileId = ?")
    .all(recipientProfileId) as PendingRecommendationRow[];
  return waiting.some((pending) => senderShows(pending).some((sent) => isSameShow(sent, show)));
}

export interface HouseholdSendPlan {
  recipients: Array<{
    profileId: string;
    /** The sender's shows the recipient already has, by show id. */
    has: string[];
    /** The shows a send would carry to them. */
    send: string[];
  }>;
}

/**
 * For each recipient, which of the sender's shows they already have and
 * which a send would carry. Show ids that are not the sender's are ignored.
 */
export function planHouseholdSend(
  senderProfileId: string,
  showIds: string[],
  recipientProfileIds: string[],
): HouseholdSendPlan {
  const findShow = db.prepare("SELECT id, title, tmdbId FROM shows WHERE id = ? AND profileId = ?");
  const shows = showIds
    .map(
      (id) =>
        findShow.get(id, senderProfileId) as Pick<ShowRow, "id" | "title" | "tmdbId"> | undefined,
    )
    .filter((show): show is Pick<ShowRow, "id" | "title" | "tmdbId"> => show != null);
  return {
    recipients: recipientProfileIds.map((profileId) => {
      const has = new Set(
        shows.filter((show) => recipientHasShow(profileId, show)).map((show) => show.id),
      );
      return {
        profileId,
        has: [...has],
        send: shows.map((show) => show.id).filter((id) => !has.has(id)),
      };
    }),
  };
}
