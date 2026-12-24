/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Sending shows to other members of the household (`POST
// /api/share/send-local` and its check, `POST /api/share/household-check`).
// A member is a household profile or a private profile registered by
// identity only, which sends and receives but holds no data here. A send
// carries its shows, as a share code does, because a private sender's
// shows are not on the server. A recipient who already has a show is left
// out of its send, and the sender sees which shows those are before
// sending; see _Avoiding repeat sends_ in docs/architecture.md.

import { db } from "../db";
import type { PendingRecommendationRow, PrivateProfileRow, ProfileRow } from "../db/types";
import { isSameTitle, readMediaType, type MediaType } from "../../src/lib/titleIdentity";
import { findExistingMatch } from "./shareImport";

/** A show as a send carries it. */
export interface SentShow {
  title: string;
  service: string | null;
  mediaType: MediaType;
  tmdbId: number | null;
  posterUrl: string | null;
}

/**
 * A show a sender offers, with the sender's own id for it, which only
 * names the show in the check's answer.
 */
export interface OfferedShow extends SentShow {
  id: string;
}

/**
 * Reads the shows a send or check names. Returns null when the value is
 * not a list of shows each with an id, a title and a media type (TV when
 * left out).
 */
export function readOfferedShows(value: unknown): OfferedShow[] | null {
  if (!Array.isArray(value)) return null;
  const shows: OfferedShow[] = [];
  for (const item of value) {
    if (item == null || typeof item !== "object") return null;
    const { id, title, service, mediaType, tmdbId, posterUrl } = item as Record<string, unknown>;
    if (typeof id !== "string" || !id || typeof title !== "string" || !title.trim()) return null;
    const readType = readMediaType(mediaType);
    if (!readType) return null;
    shows.push({
      id,
      title: title.trim(),
      service: typeof service === "string" && service ? service : null,
      mediaType: readType,
      tmdbId: typeof tmdbId === "number" && Number.isInteger(tmdbId) ? tmdbId : null,
      posterUrl: typeof posterUrl === "string" && posterUrl ? posterUrl : null,
    });
  }
  return shows;
}

/** The shows a household send carries, in the order sent. */
export function sentShows(pending: Pick<PendingRecommendationRow, "shows">): SentShow[] {
  const parsed: unknown = JSON.parse(pending.shows);
  return Array.isArray(parsed) ? (parsed as SentShow[]) : [];
}

export interface HouseholdMember {
  id: string;
  name: string;
  /** Registered by identity only; its data stays on its device. */
  private: boolean;
}

/** The household profile or registered private profile with this id. */
export function findHouseholdMember(profileId: string): HouseholdMember | undefined {
  const profile = db.prepare("SELECT id, name FROM profiles WHERE id = ?").get(profileId) as
    Pick<ProfileRow, "id" | "name"> | undefined;
  if (profile) return { ...profile, private: false };
  const registered = db
    .prepare("SELECT id, name FROM private_profiles WHERE id = ?")
    .get(profileId) as Pick<PrivateProfileRow, "id" | "name"> | undefined;
  return registered ? { ...registered, private: true } : undefined;
}

/**
 * Everyone in the household a profile can send to: household profiles and
 * registered private profiles, other than `profileId`. The rows have the
 * profile list's shape, a private profile showing as belonging to its
 * device, so the clients label both alike. A private one says which device
 * took it local, if one did (server/services/profileTakeLocal.ts), and each
 * whether it uses the household source list, on any device for a private
 * one, so a device knows whether the list is in use.
 */
export function listRecipients(profileId: string | undefined) {
  type Row = Pick<ProfileRow, "id" | "name" | "initials" | "color" | "ownerKind"> & {
    ownerDeviceName: string | null;
    takenLocalBy: string | null;
    useHouseholdSources: 0 | 1;
    private: 0 | 1;
  };
  const rows = db
    .prepare(
      `
      SELECT id, name, initials, color, ownerKind, ownerDeviceName, NULL AS takenLocalBy,
        useHouseholdSources, 0 AS private
      FROM profiles WHERE id != ?
      UNION ALL
      SELECT id, name, initials, color, 'device' AS ownerKind, ownerDeviceName, takenLocalBy,
        EXISTS (SELECT 1 FROM private_household_users WHERE privateProfileId = private_profiles.id)
          AS useHouseholdSources,
        1 AS private
      FROM private_profiles WHERE id != ?
      ORDER BY name COLLATE NOCASE ASC
    `,
    )
    .all(profileId ?? "", profileId ?? "") as Row[];
  return rows.map((row) => ({
    ...row,
    useHouseholdSources: row.useHouseholdSources === 1,
    private: row.private === 1,
  }));
}

/**
 * Whether a household member already has a show: in their library
 * (archived included) or recommendations, as accept skips it for
 * (`findExistingMatch`), or in a send still waiting in their inbox. The
 * sender's marks and the send's filtering both use this, so what is marked
 * is what is left out. A private profile's lists are not here, so for one
 * only its waiting sends count, and its device's import skips the rest.
 */
export function recipientHasShow(
  recipientProfileId: string,
  show: Pick<SentShow, "title" | "mediaType" | "tmdbId">,
): boolean {
  if (findExistingMatch(recipientProfileId, show)) return true;
  const waiting = db
    .prepare("SELECT shows FROM pending_recommendations WHERE recipientProfileId = ?")
    .all(recipientProfileId) as Pick<PendingRecommendationRow, "shows">[];
  return waiting.some((pending) => sentShows(pending).some((sent) => isSameTitle(sent, show)));
}

export interface HouseholdSendPlan {
  recipients: Array<{
    profileId: string;
    /** The offered shows the recipient already has, by the sender's id. */
    has: string[];
    /** The shows a send would carry to them. */
    send: SentShow[];
  }>;
}

/** For each recipient, which offered shows they already have and which a send would carry. */
export function planHouseholdSend(
  shows: OfferedShow[],
  recipientProfileIds: string[],
): HouseholdSendPlan {
  return {
    recipients: recipientProfileIds.map((profileId) => {
      const has = new Set(
        shows.filter((show) => recipientHasShow(profileId, show)).map((show) => show.id),
      );
      return {
        profileId,
        has: [...has],
        send: shows
          .filter((show) => !has.has(show.id))
          .map(({ title, service, mediaType, tmdbId, posterUrl }) => ({
            title,
            service,
            mediaType,
            tmdbId,
            posterUrl,
          })),
      };
    }),
  };
}
