/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import type { EpisodeMark, EpisodeMarkLike } from "./episodeMarks";
import type { RecommenderRow } from "./recommenders";
import type { MediaType } from "./titleIdentity";

// Domain types for MyTV.
//
// These mirror the SQLite schema declared at the top of `server.ts`
// and the JSON shapes returned by the API handlers. Keep them in
// sync when the schema changes (the SHOW_UPDATABLE_COLUMNS /
// SOURCE_UPDATABLE_COLUMNS allow-lists in `server.ts` are the other
// place that must be updated alongside new columns).
//
// SQLite quirks worth noting up front:
//   - BOOLEAN columns are stored as 0/1 integers and surface that way
//     over the JSON API. We type them as `0 | 1` instead of `boolean`
//     so callers don't write `if (show.isArchived === true)` and
//     silently miss the value.
//   - DATETIME columns surface as ISO strings.
//   - `tmdbData` is stored as JSON-encoded TEXT. Server reads return
//     it as a string; the TMDB search/details endpoints return the
//     parsed object inline. Several utils.ts helpers tolerate both
//     forms — see `Show.tmdbData` and `RawTmdbData`.

// --- Identity ---

// Top-level account scope. Always the literal string `'local'`: one
// household server has one account. Kept as a column and type so the
// schema and backups don't change shape.
export type AccountId = string;

// Per-user identifier within an account. UUID.
export type ProfileId = string;

// --- Profile ---

export interface Profile {
  id: ProfileId;
  accountId: AccountId;
  name: string;
  // The picture's fields (src/lib/profileAvatar.ts).
  initials: string | null;
  color: string | null;
  originKind?: "server" | "device";
  originDeviceId?: string | null;
  originDeviceName?: string | null;
  createdAt?: number;
  // Profile settings. Absent on a profile saved offline from an older
  // server, which means the defaults: own sources, search on.
  useHouseholdSources?: 0 | 1;
  householdJoinedAt?: number | null;
  searchForMatches?: 0 | 1;
}

// What the Household Sources join and leave confirmations show
// (GET /api/profiles/:id/household-sources).
export interface HouseholdSourcesStatus {
  useHouseholdSources: 0 | 1;
  householdJoinedAt: number | null;
  ownSourceCount: number;
  // Sources only the profile's own list has, and only the household's, by
  // name.
  ownOnlyCount: number;
  householdOnlyCount: number;
  // Whether another profile uses the household list.
  householdInUse: boolean;
}

// Leaving the household list either restores the profile's own list or
// replaces it with a copy of the household's.
export type HouseholdLeave = "restore" | "copy";

export interface ProfileInput {
  id?: ProfileId;
  name: string;
  initials?: string | null;
  color?: string;
  originKind?: "server" | "device";
  originDeviceId?: string | null;
  originDeviceName?: string | null;
}

export interface ProfileUpdate {
  name?: string;
  // Null takes the initials from the name again.
  initials?: string | null;
  color?: string;
  searchForMatches?: boolean;
}

// --- Show ---

// What each means is in showStatus.ts.
export type ShowStatus = "want-to-watch" | "watching" | "caught-up" | "archived" | "completed";

export interface Show {
  id: string;
  // Server-side scoping fields. Present on row reads from the API
  // but not echoed back by mutation endpoints (e.g., POST /api/shows
  // returns just `{ id, ...req.body, posterUrl }`), nor populated on
  // optimistic UI objects. The client rarely cares about these
  // because all requests are already scoped by the active profile.
  userId?: AccountId;
  profileId?: ProfileId;
  title: string;
  service: string | null;
  // TV or a movie; with tmdbId, what names the title (titleIdentity.ts).
  mediaType: MediaType;
  tmdbId: number | null;
  currentSeason: number;
  currentEpisode: number;
  // Server-owned counter bumped whenever the watch position changes.
  progressVersion?: number;
  status: ShowStatus;
  posterUrl: string | null;
  nextEpisodeReleaseDate: string | null;
  lastAiredDate: string | null;
  totalSeasons: number | null;
  totalEpisodes: number | null;
  // JSON-encoded TmdbShowData when read straight from the DB; the
  // search/details endpoints return the parsed object. Helpers in
  // `utils.ts` tolerate both shapes.
  tmdbData: string | TmdbShowData | null;
  isArchived: 0 | 1;
  lastAcknowledgedEpisode: string | null;
  // Out of 3; 0 or null is unrated (src/lib/showRating.ts).
  rating: number | null;
  // The user would pass this show on; separate from the rating, because
  // liking a show and recommending it are different judgements.
  suggestToOthers: 0 | 1;
  comments: string | null;
  lastWatchedAt: number | null;
  // Going through the specials, so they are not set aside (utils.ts).
  watchingSpecials?: 0 | 1;
  // A movie's: when a refresh found it newly available on one of the
  // profile's sources, for its NEW strip (movieAvailability.ts). Set only
  // by the refresh, like the TMDB fields, so no edit or sync carries it.
  availableSince?: number | null;
  // The exceptions to the position (episodeMarks.ts). Not a column: only the
  // list of shows carries them, and an edit sends them apart from its fields.
  marks?: EpisodeMarkLike[];
  createdAt?: number;
  updatedAt?: number;
}

// Shape accepted by `POST /api/shows`. Aligns with `addShow` callers.
export interface ShowInput {
  id?: string;
  title: string;
  service?: string | null;
  mediaType: MediaType;
  tmdbId?: number | null;
  currentSeason?: number;
  currentEpisode?: number;
  status?: ShowStatus;
  posterUrl?: string | null;
  nextEpisodeReleaseDate?: string | null;
  lastAiredDate?: string | null;
  totalSeasons?: number | null;
  totalEpisodes?: number | null;
  tmdbData?: TmdbShowData | string | null;
  isArchived?: 0 | 1;
  lastAcknowledgedEpisode?: string | null;
  rating?: number | null;
  suggestToOthers?: 0 | 1;
  comments?: string | null;
}

// Subset of columns the server allow-lists for PATCH /api/shows/:id
// (mirrors SHOW_UPDATABLE_COLUMNS in server.ts).
export type ShowUpdate = Partial<
  Pick<
    Show,
    | "title"
    | "service"
    | "tmdbId"
    | "currentSeason"
    | "currentEpisode"
    | "status"
    | "posterUrl"
    | "nextEpisodeReleaseDate"
    | "lastAiredDate"
    | "totalSeasons"
    | "totalEpisodes"
    | "tmdbData"
    | "isArchived"
    | "lastAcknowledgedEpisode"
    | "rating"
    | "suggestToOthers"
    | "comments"
    | "lastWatchedAt"
    | "watchingSpecials"
  >
>;

// --- Source ---

export type SourceType = "streaming" | "ota";

export interface Source {
  id: string;
  // See `Show.userId` / `Show.profileId` for the same scoping note.
  userId?: AccountId;
  profileId?: ProfileId;
  name: string;
  type: SourceType;
  isActive: 0 | 1;
  networkName: string | null;
  aliasForSourceId?: string | null;
  providedBySourceId?: string | null;
  suspendedAt?: number | null;
  detailsVersion?: number;
  availabilityVersion?: number;
  relationshipVersion?: number;
  updatedAt?: number;
}

export interface SourceInput {
  id?: string;
  name: string;
  type: SourceType;
  isActive?: 0 | 1;
  networkName?: string | null;
  aliasForSourceId?: string | null;
  providedBySourceId?: string | null;
  suspendedAt?: number | null;
}

export type SourceUpdate = Partial<
  Pick<
    Source,
    | "name"
    | "type"
    | "isActive"
    | "networkName"
    | "aliasForSourceId"
    | "providedBySourceId"
    | "suspendedAt"
  >
>;

// --- Recommendation ---

export interface Recommendation {
  id: string;
  // See `Show.userId` / `Show.profileId` for the same scoping note.
  userId?: AccountId;
  profileId?: ProfileId;
  title: string;
  // Who recommended it is in the recommender rows (`RecommenderRow`).
  notes: string | null;
  service: string | null;
  mediaType: MediaType;
  tmdbId: number | null;
  posterUrl: string | null;
  // TMDB's `/tv/:id` or `/movie/:id` details with the watch region's
  // providers, stored on the server and refreshed with the shows. Null
  // until the card first fills them in.
  tmdbData?: TmdbShowData | null;
  createdAt?: number;
}

export interface RecommendationInput {
  id?: string;
  title: string;
  notes?: string | null;
  service?: string | null;
  mediaType: MediaType;
  tmdbId?: number | null;
  posterUrl?: string | null;
}

// --- Contact ---

// `friendProfileId` is the friend's profile id (the sender of a
// share bundle, from the receiver's perspective). It used to be
// called `profileId`, which collided with every other table's
// `profileId` meaning "the owner's profile this row belongs to."
//
// On the wire, friend-invite payloads (`mytv-friend-invite`) carry
// a top-level `profileId` field that is the *sender's* own profile
// id; the receiver stores that value as `friendProfileId` here.
// The wire field stays `profileId` for backward compatibility with
// already-shared invites.
export interface Contact {
  id: string;
  userId?: AccountId;
  // The owning profile id: each profile keeps its own friends list.
  // Optional on the wire shape because some response projections
  // still omit it.
  profileId?: ProfileId;
  name: string;
  friendProfileId: ProfileId | null;
  updatedAt?: number;
}

export interface ContactInput {
  id?: string;
  name: string;
  friendProfileId?: ProfileId | null;
}

// --- TMDB ---

// What gets persisted into `shows.tmdbData`. This is the raw TMDB
// `/tv/:id` response (snake_case fields) with our injected `service`
// suggestion field added at the top level, or for a movie the
// `/movie/:id` response with its release dates (the watch region's only)
// and no `service`; both add `watch_region` and `watch_providers`. Older rows may have been
// written with camelCase season fields, which is why utils.ts
// helpers fall back via `season_number ?? seasonNumber`.
export interface TmdbShowData {
  id?: number;
  name?: string;
  overview?: string;
  poster_path?: string | null;
  status?: string; // 'Returning Series' | 'Ended' | 'Canceled' | 'In Production' | ...
  number_of_seasons?: number;
  number_of_episodes?: number;
  first_air_date?: string;
  // A movie's title and theatrical release date; TV uses `name` and
  // `first_air_date`.
  title?: string;
  release_date?: string;
  // A movie's length in minutes.
  runtime?: number;
  release_dates?: { results?: TmdbReleaseDates[] };
  vote_average?: number;
  networks?: Array<{ id?: number; name: string }>;
  next_episode_to_air?: TmdbEpisodeRef | null;
  last_episode_to_air?: TmdbEpisodeRef | null;
  seasons?: TmdbSeason[];
  // TMDB's own top pick: the first current provider in `watch_region`,
  // else `networks[0].name`. Not used for suggestions: clients match the
  // providers and networks against the profile's sources instead
  // (`suggestServices` in sourceGraph.ts).
  service?: string | null;
  watch_region?: string;
  watch_providers?: TmdbWatchProviders | null;
}

export interface TmdbReleaseDates {
  iso_3166_1: string;
  release_dates?: Array<{ release_date?: string; type?: number }>;
}

export interface TmdbWatchProviders {
  link?: string;
  flatrate?: TmdbWatchProvider[];
  ads?: TmdbWatchProvider[];
  free?: TmdbWatchProvider[];
  buy?: TmdbWatchProvider[];
  rent?: TmdbWatchProvider[];
}

export interface TmdbWatchProvider {
  provider_id?: number;
  provider_name: string;
  logo_path?: string | null;
  display_priority?: number;
}

export interface TmdbEpisodeRef {
  air_date?: string | null;
  season_number?: number;
  episode_number?: number;
  name?: string;
}

// Canonical (snake_case) season shape from TMDB. Older cached rows
// may carry camelCase aliases (`seasonNumber`, `episodeCount`,
// `airDate`); helpers must tolerate both.
export interface TmdbSeason {
  season_number?: number;
  episode_count?: number;
  air_date?: string | null;
  name?: string;
  episodes?: TmdbSeasonEpisode[];
  // camelCase aliases observed in older cached rows
  seasonNumber?: number;
  episodeCount?: number;
  airDate?: string | null;
}

export interface TmdbSeasonEpisode {
  // TMDB's own id, which an episode mark records. Older cached rows lack it.
  id?: number;
  episode_number?: number;
  episodeNumber?: number;
  air_date?: string | null;
  airDate?: string | null;
  name?: string;
}

// `/api/tmdb/search` results: TV and movies, as TMDB ranks them.
export interface TmdbSearchSuggestion {
  mediaType: MediaType;
  tmdbId: number;
  title: string;
  year: string | null;
  posterUrl: string | null;
}

// `/api/tmdb/show/:id` response (camelCase, server-mapped).
export interface TmdbShowDetails {
  title: string;
  tmdbId: number;
  year: string;
  rating: number | null;
  seasonsCount: number;
  seasons: Array<{
    seasonNumber: number;
    episodeCount: number;
    name: string;
    airDate: string | null;
  }>;
}

// `/api/tmdb/show/:id/season/:season` response.
export interface TmdbSeasonDetails {
  episodes: Array<{
    // TMDB's own id; an answer saved before it was sent lacks it.
    id?: number;
    episodeNumber: number;
    name: string;
    airDate: string | null;
  }>;
}

// `/api/search` response. The `source` field distinguishes TMDB-backed
// hits from the Gemini fallback used when no TMDB key is configured. A
// movie has no service, episode dates, totals or seasons.
export interface SearchResult {
  mediaType: MediaType;
  title: string;
  tmdbId?: number;
  service?: string;
  posterUrl?: string;
  nextEpisodeReleaseDate?: string | null;
  lastAiredDate?: string | null;
  totalSeasons?: number;
  totalEpisodes?: number;
  tmdbData?: TmdbShowData;
  description?: string;
  seasons?: Array<{
    seasonNumber: number;
    episodeCount: number;
    name: string;
    airDate: string | null;
  }>;
  source: "tmdb" | "ai";
}

// --- Share / import ---

export interface ShareBundleResponse {
  // The message to send: the shows readably, then the code MyTV imports
  // (server/services/share.ts).
  payload: string;
  // What the code holds.
  bundle: ShareBundle;
}

// "I sent this friend this show": a row of the sent record.
export interface SentRecommendation {
  id: string;
  profileId: ProfileId;
  friendProfileId: ProfileId;
  mediaType: MediaType;
  tmdbId: number | null;
  title: string;
  sentAt: number;
}

// What a household send did: who got a send and how many shows it
// carried, and who was skipped because they already had every show.
// Someone a household send can go to (`GET /api/share/recipients`): a
// household profile, or a private profile registered from its device,
// which holds no data on the server.
export interface HouseholdRecipient extends Profile {
  private: boolean;
}

// A show offered in a household send. The send carries it as it is now;
// `id` only names it in the check's answer.
export type OfferedShow = Pick<
  Show,
  "id" | "title" | "service" | "mediaType" | "tmdbId" | "posterUrl"
>;

export interface HouseholdSendResult {
  success: true;
  sent: Array<{ profileId: ProfileId; showCount: number }>;
  skipped: ProfileId[];
}

export interface ShareBundle {
  senderName: string;
  shows: Array<{
    title: string;
    service?: string | null;
    // TV when left out.
    mediaType?: MediaType;
    tmdbId?: number | null;
    posterUrl?: string | null;
  }>;
  timestamp: number;
}

// `importShareBundle` returns either a dry-run preview, a committed
// import result, or — if the request was queued offline — an offline
// envelope. The fields are merged into one interface (all optional)
// so consumers can branch on `offline` / `preview` without narrowing.
// A discriminated union would be tighter, but it would require each
// consumer to add `'preview' in res` checks; that cleanup is deferred
// until strict mode lands (see `docs/code-review-2026-05.md` item #3).
export interface ShareImportResponse {
  success?: true;
  offline?: boolean;
  preview?: boolean;
  showsCount?: number;
  /** Shows the import adds that this friend has not sent before. */
  newCount?: number;
  /** Shows the import adds again because this friend sent them before. */
  receivedBeforeCount?: number;
  /** Shows already in the recommendations or library, which it skips. */
  duplicateCount?: number;
  shows?: Array<{ title: string; mediaType: MediaType; posterUrl: string | null }>;
  count?: number;
  from?: string;
}

// Thrown by the API client (as a populated Error) when the server
// rejects an inbound bundle because the sender's profile id isn't in
// the recipient's contacts. The client uses these fields to prompt
// the user to add the contact and retry.
export interface UnrecognizedSenderError {
  error: string;
  unrecognizedProfileId: ProfileId;
  senderName: string;
}

// `importData` returns either a success envelope or an error message
// (and may carry the offline-queued shape too). Loosely typed for the
// same staging reason as `ShareImportResponse`.
export interface ImportDataResponse {
  success?: true;
  offline?: boolean;
  error?: string;
  counts?: Record<string, number>;
  /** A full Replace from another system gave this server a new install id. */
  instanceChanged?: boolean;
}

// `deleteSource` returns the SQLite changes count (or the offline
// envelope on a queued request).
export interface DeleteSourceResponse {
  status?: string;
  changes?: number;
  offline?: boolean;
}

// --- Export / import ---

export interface ExportPayload {
  type: "mytv-backup-shows" | "mytv-backup-all" | "mytv-backup-full";
  // Version of the backup document itself (server/backupFormat.ts).
  backupFormat?: number;
  userId?: string;
  accountId?: AccountId;
  profileId?: ProfileId;
  shows?: Show[];
  sources?: Source[];
  recommendations?: Recommendation[];
  contacts?: Contact[];
  // Who recommended each show and recommendation (src/lib/recommenders.ts).
  // A shows-only backup carries the shows' rows.
  recommenders?: Array<RecommenderRow & { userId: string }>;
  episodeMarks?: Array<EpisodeMark & { userId: string }>;
  profile?: Profile | null;
  // Added in the household-sources change. Optional on read so old
  // backup files (no `settings` field) still parse. Replace-mode
  // import applies these; merge mode ignores them (target wins on
  // settings — see server/routes/dataIO.ts).
  settings?: {
    householdSources: boolean;
    enableAI: boolean;
    showRecommendations: boolean;
  };
  // Per-database GUID. Embedded in every backup so the import
  // flow can warn when a backup looks like it came from a different
  // MyTV install. Optional on read so backups predating this field
  // (and bundles received from friends) still parse.
  instanceId?: string;
  // The exporting server's display name (MYTV_SERVER_NAME) and mDNS
  // hostname label (MDNS_NAME). For people to recognise where a backup
  // came from; never used to match servers. Absent on older backups.
  serverName?: string;
  mdnsName?: string;
  // Full server backup carries every profile's data + every
  // account-scoped table. The fields below are present only on
  // `mytv-backup-full`. profiles[] is the array of profile rows;
  // shows / sources / recommendations / etc. above are unioned
  // across all profiles in this case.
  profiles?: Profile[];
  accountSettings?: Array<{
    accountId: string;
    key: string;
    value: string | null;
    updatedAt?: number;
  }>;
  receivedRecommendations?: Array<unknown>;
  sentRecommendations?: Array<unknown>;
  pendingRecommendations?: Array<unknown>;
}

// --- App config ---

// `/api/config` response. Used by AuthContext to surface
// TMDB-dependent features and server identity.
//
// `instanceId` is a per-database GUID generated on first server
// boot and embedded in every backup payload. The DataManager uses
// it to warn before restoring a backup from a different MyTV
// install. `mdnsName` is the configured mDNS hostname (e.g. the
// 'mytv' in `mytv.local`). Used as a filename hint
// when generating backup downloads. `serverName` is human display
// text and is deliberately separate from the network hostname.
// `backupFormat` is the newest backup format this server can import
// (see server/backupFormat.ts), so the DataManager can refuse a backup
// before asking how to import it. Absent from older servers and stale
// cached configs; the server's own check still applies.
export interface AppConfig {
  hasTmdb: boolean;
  canProvideTmdbKey?: boolean;
  instanceId?: string;
  mdnsName?: string | null;
  serverName?: string;
  backupFormat?: number;
}

// `GET /api/https` (server/routes/https.ts): the certificate of the server's Caddy, which devices
// install, and the Flutter build's HTTPS address. `certificate` is null when Caddy has no
// certificate authority.
export interface ServerCertificate {
  name: string;
  sha256: string;
  sha1: string;
  // ISO 8601.
  expires: string;
  // Not the certificate devices were given, until the user acknowledges it (server/caddyRootChange.ts).
  changed: boolean;
}

export interface HttpsInfo {
  certificate: ServerCertificate | null;
  flutterWebAddress: string | null;
  // Which MyTV the server is, as its log's first line says: "MyTV 0.6.0, build e96440b".
  serverBuild: string;
}

// --- Account-level settings ---

// Persisted server-side in `account_settings` (key/value, scoped by
// accountId) so they ride along with backups. Household Sources and
// Search for Matches are each profile's (`Profile`).
export interface AccountSettings {
  showRecommendations: boolean;
}

// --- API client envelopes ---

// What `fetchWithAuth` returns when an offline write is queued
// instead of sent. Callers that distinguish optimistic vs confirmed
// writes can narrow on `offline === true`.
export interface OfflineQueuedResponse {
  success: true;
  offline: true;
  id: string;
}

// Generic acknowledgement returned by mutation endpoints.
export interface ApiSuccess {
  success: true;
}
