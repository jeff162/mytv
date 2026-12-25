/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Row shapes for `db.prepare(...).get()` / `.all()` results.
//
// better-sqlite3's typings return `unknown` from those calls so the
// caller has to assert. The rest of the server used `as any` for
// that, which silently allowed typo'd column names. These interfaces
// match the post-migration schema (see `database-migrations.ts` for
// the column inventory and `server/db.ts` for the bootstrap CREATE
// statements). Add a row type here when you add a table; rename
// here when you rename a column. They aren't enforced against the
// real schema at runtime — they're a developer aid, not validation.
//
// Naming convention: `<Table>Row` for the shape `SELECT *` returns, except
// shows and recommendations, which are read joined with their title:
// `Stored<Table>Row` is the table's own.
// For projections (`SELECT id, name FROM ...`) use `Pick<TableRow,
// 'id' | 'name'>` at the call site rather than minting a one-off
// type per query.

import type { MediaType } from "../../src/lib/titleIdentity";

export interface ProfileRow {
  id: string;
  name: string;
  // The profile picture's fields (src/lib/profileAvatar.ts).
  initials: string | null;
  color: string | null;
  ownerKind: "server" | "device";
  ownerDeviceId: string | null;
  ownerDeviceName: string | null;
  createdAt: number;
  // The profile's Options (server/services/householdSources.ts).
  useHouseholdSources: 0 | 1;
  householdJoinedAt: number | null;
  searchForMatches: 0 | 1;
}

/** What TMDB says about a show or movie, once for every profile (server/titles.ts). */
export interface TitleRow {
  mediaType: MediaType;
  tmdbId: number;
  // Null until details with a name arrive; readers then use the row's own.
  title: string | null;
  posterUrl: string | null;
  nextEpisodeReleaseDate: string | null;
  lastAiredDate: string | null;
  totalSeasons: number | null;
  totalEpisodes: number | null;
  // JSON text of TMDB's details, as services/tmdb.ts shapes them.
  tmdbData: string | null;
  // The region tmdbData's providers are for.
  watchRegion: string | null;
  // When TMDB last answered. Null for details that came another way, whose
  // age is unknown.
  fetchedAt: number | null;
}

/** The `shows` table's own columns. */
export interface StoredShowRow {
  id: string;
  profileId: string;
  title: string;
  service: string | null;
  mediaType: MediaType;
  tmdbId: number | null;
  currentSeason: number;
  currentEpisode: number;
  progressVersion: number;
  status: string;
  isArchived: 0 | 1;
  lastAcknowledgedEpisode: string | null;
  rating: number | null;
  suggestToOthers: 0 | 1;
  comments: string | null;
  lastWatchedAt: number | null;
  createdAt: number;
  updatedAt: number;
  availableSince: number | null;
  watchingSpecials: 0 | 1;
}

/** A show with its title's details, as SHOW_SELECT reads it. */
export type ShowRow = StoredShowRow &
  Pick<
    TitleRow,
    | "posterUrl"
    | "nextEpisodeReleaseDate"
    | "lastAiredDate"
    | "totalSeasons"
    | "totalEpisodes"
    | "tmdbData"
  >;

export interface SourceRow {
  id: string;
  profileId: string;
  name: string;
  type: "streaming" | "ota";
  isActive: 0 | 1;
  networkName: string | null;
  aliasForSourceId: string | null;
  providedBySourceId: string | null;
  suspendedAt: number | null;
  detailsVersion: number;
  availabilityVersion: number;
  relationshipVersion: number;
  updatedAt: number;
}

/** The `recommendations` table's own columns. */
export interface StoredRecommendationRow {
  id: string;
  profileId: string;
  title: string;
  notes: string | null;
  service: string | null;
  mediaType: MediaType;
  tmdbId: number | null;
  createdAt: number;
  updatedAt: number;
}

/** A recommendation with its title's details, as RECOMMENDATION_SELECT reads it. */
export type RecommendationRow = StoredRecommendationRow & Pick<TitleRow, "posterUrl" | "tmdbData">;

export interface ContactRow {
  id: string;
  // profileId is the *owning* profile (the local user who added
  // this friend). Nullable on the column because of the v12
  // migration window, which left rows with no profile NULL, but
  // every code path that inserts a new row sets it.
  profileId: string | null;
  name: string;
  friendProfileId: string | null;
  updatedAt: number;
}

// instance is a server-wide singleton (the `singleton = 1` check
// constraint enforces single-rowness). Populated lazily by
// `server/instance.ts:getInstanceId()`. Surfaced via /api/config
// and embedded in every backup so cross-system restores can warn.
// caddyRootSha256 is the Caddy root certificate devices trust, null until
// one is seen (server/caddyRootChange.ts).
export interface InstanceRow {
  singleton: 1;
  instanceId: string;
  createdAt: number;
  caddyRootSha256: string | null;
  // Looking for new MyTV releases (server/releaseCheck.ts).
  releaseCheckEnabled: 0 | 1;
  releaseCheckedAt: number | null;
  latestRelease: string | null;
}

export interface SyncOperationRow {
  sequence: number;
  operationId: string;
  profileId: string;
  deviceId: string;
  entityType: string;
  entityId: string | null;
  action: string;
  payload: string | null;
  createdAt: number;
  receivedAt: number;
  appliedAt: number | null;
  requestMethod: string | null;
  requestUrl: string | null;
}

export interface SyncDeviceRow {
  deviceId: string;
  profileId: string;
  name: string | null;
  lastPulledSequence: number;
  createdAt: number;
  updatedAt: number;
  lastSeenAt: number;
}

export interface PendingRecommendationRow {
  id: string;
  senderProfileId: string;
  recipientProfileId: string;
  // JSON-encoded array of the shows sent, as they were when sent
  // (`SentShow` in server/services/householdShare.ts).
  shows: string;
  sentAt: number;
}

// A private profile registered by identity only, so household profiles
// can send to it and it can send (server/services/householdShare.ts).
export interface PrivateProfileRow {
  id: string;
  name: string;
  initials: string | null;
  color: string | null;
  ownerDeviceName: string | null;
  // The device that took the profile local (server/services/profileTakeLocal.ts),
  // or null for a profile only ever private.
  takenLocalBy: string | null;
  registeredAt: number;
}

// A device's copy of a private profile that uses the household source list
// (server/services/privateProfiles.ts).
export interface PrivateHouseholdUserRow {
  privateProfileId: string;
  deviceId: string;
}

// Joined projection used by GET /api/share/inbox.
export interface PendingRecommendationWithSenderRow extends PendingRecommendationRow {
  senderName: string;
}

export interface ReceivedRecommendationRow {
  id: string;
  profileId: string;
  mediaType: MediaType;
  tmdbId: number | null;
  contactId: string;
  receivedAt: number;
  /** The sender's profile id, from the share code. Null only on a row
   * restored from a backup that lacked it. */
  friendProfileId: string | null;
  title: string | null;
}

/** "I sent this friend this show": one row per show per tagged friend per
 * send. Keyed by the friend's profile id and the show's media type, TMDB id
 * and title, which outlive the contact row and the library show. */
export interface SentRecommendationRow {
  id: string;
  profileId: string;
  friendProfileId: string;
  mediaType: MediaType;
  tmdbId: number | null;
  title: string;
  sentAt: number;
}

export interface ShowRecommenderRow {
  showId: string;
  contactId: string;
}

export interface RecommendationRecommenderRow {
  recommendationId: string;
  contactId: string;
}

// Generic helper for `SELECT COUNT(*) as count ...` queries.
export interface CountRow {
  count: number;
}
