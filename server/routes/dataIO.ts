/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Backup / restore / wipe endpoints. Three import strategies:
//
//   - 'replace'         — drop the active profile's rows that the
//                         backup carries (shows only, for a
//                         shows-only backup) and insert the
//                         backup's. Raises the sync generations of
//                         what it replaced, so devices reload
//                         (server/services/syncGenerations.ts).
//   - 'additive'        — merge by TMDB title (media type and
//                         tmdbId) / lowercase-name match (a show or
//                         recommendation without a tmdbId by row id,
//                         then title of the same media type:
//                         `matchHandEnteredTitles`); compares
//                         updatedAt timestamps and skips older rows.
//   - 'recommendations' — a backup payload of shows is treated as
//                         a list of recommendations from a named
//                         recommender (the import payload's
//                         `recommenderName`). Used to import a
//                         friend's library as suggestions rather
//                         than as your own watch state. A show
//                         already recommended gets the name added
//                         to its recommenders.
//
// Source lists (the backup import rules in docs/architecture.md):
//   - Export: `sources` is the list the profile uses, the household's
//     (rows keyed by the `__household__` sentinel) while it uses that,
//     and then `ownSources` is the profile's own list. The profile row
//     says which (`useHouseholdSources`).
//   - Import keeps the target profile's choice of list (`restoreSourceLists`):
//     the backup's own list restores into the profile's own list, and its
//     household list into the household list when the target uses that. A
//     target using its own list takes the backup's household list when the
//     backup has no own list, as one from before profiles chose.
//   - Replace import: each list restored is emptied and the backup's
//     sources are written into it. Replacing the household list raises
//     its generation too.
//   - Additive (merge) import: each list's sources are merged in. For
//     each source in the backup, if a same-named row already exists in
//     the target the target wins entirely (including suspendedAt).
//     Sources only present in the backup are inserted with their
//     suspendedAt preserved.
//   - Either way, "Same as" / "Provided by" links follow their
//     source to the id it has after the import; a link to a source
//     the backup lacks is dropped.
//   - Search for Matches comes from the backup on Replace, and stays the
//     target's on a merge. So do the name and picture, which Replace takes
//     only from a backup of the same profile.
//
// `/api/export/recommendations` is a share code (server/services/share.ts)
// of the user's whole library rather than a hand-picked selection.

import { apiRouter } from "../apiRouter";
import crypto from "crypto";
import { compactDatabase, db, matchKey } from "../db";
import { LATEST_SCHEMA_VERSION } from "../../database-migrations";
import { BACKUP_FORMAT_VERSION, readBackupMediaTypes, upgradeBackupFormat } from "../backupFormat";
import { profileRoutes } from "../auth";
import { cleanupCachedImage } from "../imageCache";
import { buildShareCode } from "../services/share";
import { computeIntegrityHash } from "../integrityHash";
import { raiseSyncGeneration } from "../services/syncGenerations";
import { deleteProfileRows } from "../services/profileDeletion";
import { friendProfileIdFor } from "../friendLink";
import { readSourceType } from "../sourceType";
import { insertRecommendation, insertShow, insertSource } from "../rowInserts";
import {
  offerEditedDetails,
  profilePosterUrls,
  RECOMMENDATION_SELECT,
  SHOW_SELECT,
} from "../titles";
import { getSourceScopeId, HOUSEHOLD_SOURCE_SCOPE_ID, usesHouseholdSources } from "../sourceScope";
import { dropHouseholdSourcesIfUnused } from "../services/householdSources";
import { recordServerSyncOperation } from "../services/syncLog";
import { getInstanceId, getMdnsName, getServerName, setInstanceId } from "../instance";
import { isCaddyRootFingerprint, rememberCaddyRoot, rememberedCaddyRoot } from "../caddyRootChange";
import { refreshMdnsAnnouncement } from "../mdns";
import type { ContactRow, ProfileRow, RecommendationRow, ShowRow, SourceRow } from "../db/types";
import { recordFieldEdits } from "../services/fieldEdits";
import { normalizeColor, normalizeInitials } from "../../src/lib/profileAvatar";
import { isValidRating, MAX_RATING } from "../../src/lib/showRating";
import { isShowStatus, SHOW_STATUSES } from "../../src/lib/showStatus";
import { fillMessage, SHARED_MESSAGES } from "../../src/lib/sharedMessages";
import { readEpisodeMark, withoutSeasonZeroPositions } from "../../src/lib/episodeMarks";
import { isRecommenderParentKind, matchFriendByName } from "../../src/lib/recommenders";
import { hasMarkedShow, listEpisodeMarks, storeEpisodeMark } from "../services/episodeMarks";
import { insertRecommender } from "../services/recommenders";
import type { MediaType } from "../../src/lib/titleIdentity";

// The fields a Merge copies from a backup's newer copy of a show, recorded
// as edited at the backup row's time so newest edit wins still holds for
// them (server/services/fieldEdits.ts).
const MERGED_SHOW_FIELDS = [
  "currentSeason",
  "currentEpisode",
  "status",
  "rating",
  "suggestToOthers",
  "comments",
  "lastWatchedAt",
  "isArchived",
  "lastAcknowledgedEpisode",
  "watchingSpecials",
];

// The tables a full backup holds, by the backup's key for each. A full
// Replace empties exactly these before restoring them. The rest of the
// schema (the install's identity and the sync bookkeeping) stays with the
// server; `tests/fullBackup.test.ts` fails on a table in neither list. Each
// title's details go inside the rows that use it (BACKUP_SELECTS), so a backup
// reads the same however the server stores them.
export const FULL_BACKUP_TABLES = {
  profiles: "profiles",
  shows: "shows",
  sources: "sources",
  recommendations: "recommendations",
  contacts: "contacts",
  recommenders: "recommenders",
  episodeMarks: "episode_marks",
  receivedRecommendations: "received_recommendations",
  sentRecommendations: "sent_recommendations",
  pendingRecommendations: "pending_recommendations",
  privateProfiles: "private_profiles",
  privateHouseholdUsers: "private_household_users",
} as const;

// How a backup reads a table whose rows carry their title's details.
const BACKUP_SELECTS: Partial<Record<string, string>> = {
  shows: SHOW_SELECT,
  recommendations: RECOMMENDATION_SELECT,
};

const router = apiRouter();
const profileRoute = profileRoutes(router);

// Backups aren't encrypted, so the hash detects corruption, not tampering.
export { computeIntegrityHash };

interface IntegrityCheckResult {
  ok: boolean;
  reason?: string;
}

// Verify a backup's `integrityHash` against a fresh hash of its
// other fields. The caller passes the backup file exactly as exported,
// never the import request around it, so import options can't leak
// into the hash. A missing hash is refused too: every backup that
// passes the format check was written by a version that adds one, so
// a missing hash means the file was edited. Mismatch is a hard failure
// because the alternative is silently importing a corrupted file.
function verifyBackupIntegrity(
  body: { integrityHash?: unknown } & Record<string, unknown>,
): IntegrityCheckResult {
  if (typeof body !== "object" || body == null || Array.isArray(body)) {
    return { ok: false, reason: "Backup payload is not an object." };
  }
  const claimed = body.integrityHash;
  if (claimed === undefined || claimed === null) {
    return {
      ok: false,
      reason: SHARED_MESSAGES.backupHashMissing,
    };
  }
  if (typeof claimed !== "string") {
    return { ok: false, reason: "integrityHash is present but not a string." };
  }
  const { integrityHash: _omit, ...rest } = body;
  void _omit;
  const computed = computeIntegrityHash(rest);
  if (computed !== claimed) {
    return {
      ok: false,
      reason: SHARED_MESSAGES.backupHashMismatch,
    };
  }
  return { ok: true };
}

profileRoute.get("/api/export", (req, res) => {
  try {
    const type = req.query.type; // 'shows' | 'all' | 'full'
    const instanceId = getInstanceId();

    if (type === "full") {
      // "Full" is a server-wide snapshot: every profile, every
      // row, every share cross-reference. Restoring
      // it overwrites everything. That is acceptable because the
      // whole server belongs to one household.
      const snapshot = db.transaction(() =>
        Object.fromEntries(
          Object.entries(FULL_BACKUP_TABLES).map(([key, table]) => [
            key,
            db.prepare(BACKUP_SELECTS[table] ?? `SELECT * FROM ${table}`).all(),
          ]),
        ),
      )();

      const payload = {
        type: "mytv-backup-full",
        backupFormat: BACKUP_FORMAT_VERSION,
        schemaVersion: LATEST_SCHEMA_VERSION,
        exportedAt: Date.now(),
        instanceId,
        serverName: getServerName(),
        mdnsName: getMdnsName(),
        // Lets a restore on a fresh install see that devices trust another root.
        caddyRootSha256: rememberedCaddyRoot(),
        ...snapshot,
      };
      res.json({ ...payload, integrityHash: computeIntegrityHash(payload) });
      return;
    }

    const shows = db.prepare(`${SHOW_SELECT} WHERE shows.profileId = ?`).all(req.profileId);

    if (type === "shows") {
      const payload = {
        type: "mytv-backup-shows",
        backupFormat: BACKUP_FORMAT_VERSION,
        schemaVersion: LATEST_SCHEMA_VERSION,
        exportedAt: Date.now(),
        instanceId,
        serverName: getServerName(),
        mdnsName: getMdnsName(),
        profileId: req.profileId,
        shows,
        sources: [],
        recommendations: [],
        contacts: [],
        // The shows' own recommenders; links to friends the backup does
        // not carry are kept on restore when the friend is still there.
        recommenders: db
          .prepare("SELECT * FROM recommenders WHERE profileId = ? AND parentKind = 'show'")
          .all(req.profileId),
        episodeMarks: listEpisodeMarks(req.profileId),
        profile: null,
      };
      res.json({ ...payload, integrityHash: computeIntegrityHash(payload) });
      return;
    }

    const sourceScopeId = getSourceScopeId(req.profileId);
    const sources = db.prepare("SELECT * FROM sources WHERE profileId = ?").all(sourceScopeId);
    const ownSources =
      sourceScopeId === HOUSEHOLD_SOURCE_SCOPE_ID
        ? db.prepare("SELECT * FROM sources WHERE profileId = ?").all(req.profileId)
        : undefined;
    const recommendations = db
      .prepare(`${RECOMMENDATION_SELECT} WHERE recommendations.profileId = ?`)
      .all(req.profileId);
    const contacts = db.prepare("SELECT * FROM contacts WHERE profileId = ?").all(req.profileId);
    const recommenders = db
      .prepare("SELECT * FROM recommenders WHERE profileId = ?")
      .all(req.profileId);

    const profile = db.prepare("SELECT * FROM profiles WHERE id = ?").get(req.profileId) || null;

    const payload = {
      type: "mytv-backup-all",
      backupFormat: BACKUP_FORMAT_VERSION,
      schemaVersion: LATEST_SCHEMA_VERSION,
      exportedAt: Date.now(),
      instanceId,
      serverName: getServerName(),
      mdnsName: getMdnsName(),
      profileId: req.profileId,
      shows,
      sources,
      ...(ownSources ? { ownSources } : {}),
      recommendations,
      contacts,
      recommenders,
      episodeMarks: listEpisodeMarks(req.profileId),
      profile,
    };
    res.json({ ...payload, integrityHash: computeIntegrityHash(payload) });
  } catch (e: any) {
    console.error("[ERROR] Export Data:", e);
    res.status(500).json({ error: e.message });
  }
});

profileRoute.post("/api/export/recommendations", (req, res) => {
  try {
    const user = db.prepare("SELECT id, name FROM profiles WHERE id = ?").get(req.profileId) as
      Pick<ProfileRow, "id" | "name"> | undefined;
    if (!user) return res.status(404).json({ error: "Profile not found." });

    const shows = db.prepare(`${SHOW_SELECT} WHERE shows.profileId = ?`).all(req.profileId) as Pick<
      ShowRow,
      "title" | "service" | "mediaType" | "tmdbId" | "posterUrl"
    >[];

    // The share code's JSON, without the message around it, because it is
    // saved as a file rather than pasted.
    res.json(
      buildShareCode(req.profileId, {
        senderName: req.body.senderName || user.name,
        shows: shows.map((s) => ({
          title: s.title,
          service: s.service,
          mediaType: s.mediaType,
          tmdbId: s.tmdbId,
          posterUrl: s.posterUrl,
        })),
        timestamp: Date.now(),
      }),
    );
  } catch (e: any) {
    res.status(500).json({ error: e.message });
  }
});

// Pairs the backup's shows (or recommendations) that have no TMDB id with
// the profile's, so merging the same backup again updates or skips them
// instead of adding copies. A backup restored into the profile it came from
// keeps its row ids, so those match first, a row since matched by Find on
// TMDB included; any left over match by title, ignoring case and surrounding
// spaces, among rows of the same media type that have no TMDB id. Each
// profile row pairs at most once, so two sharing a title stay two. Flutter's device restore pairs them the same way
// (`_matchHandEnteredTitles` in `backup_import.dart`), held to
// `test/fixtures/backup-merge.json`.
export function matchHandEnteredTitles<
  B extends { id?: unknown; title?: unknown; mediaType?: unknown; tmdbId?: unknown },
  P extends { id: string; title: string; mediaType: MediaType; tmdbId: number | null },
>(backupRows: B[], profileRows: P[]): Map<B, P> {
  const unmatched = backupRows.filter((row) => row.tmdbId == null);
  const available = [...profileRows];
  const matches = new Map<B, P>();
  const pair = (isMatch: (backup: B, profile: P) => boolean) => {
    for (const backup of unmatched) {
      if (matches.has(backup)) continue;
      const index = available.findIndex((profile) => isMatch(backup, profile));
      if (index >= 0) matches.set(backup, available.splice(index, 1)[0]);
    }
  };
  const titleKey = (title: unknown) =>
    String(title ?? "")
      .trim()
      .toLowerCase();
  const sameMediaType = (backup: B, profile: P) => (backup.mediaType ?? "tv") === profile.mediaType;
  pair((backup, profile) => backup.id === profile.id && sameMediaType(backup, profile));
  pair(
    (backup, profile) =>
      profile.tmdbId == null &&
      sameMediaType(backup, profile) &&
      titleKey(backup.title) === titleKey(profile.title),
  );
  return matches;
}

// Request body: `{ backup, strategy?, recommenderName? }`. `backup` is
// the exported file untouched; the import options sit beside it so they
// can never change what the integrity hash covers.
profileRoute.post("/api/import", (req, res) => {
  const { backup: rawBackup, strategy = "additive", recommenderName } = req.body;
  const importName =
    (typeof recommenderName === "string" && recommenderName.trim()) || "Backup Import";
  if (!rawBackup || typeof rawBackup !== "object" || Array.isArray(rawBackup)) {
    return res.status(400).json({ error: "Request must include the backup file as `backup`." });
  }

  // The format check comes first: a newer format may not hash the same
  // way, and an older one would be refused anyway.
  const format = upgradeBackupFormat(rawBackup);
  if (!format.ok) {
    return res.status(400).json({ error: format.error });
  }

  // Integrity check before any side effects. A missing or mismatched
  // hash is refused with a 400 — silent partial imports of corrupted
  // data are the worst-case outcome we're protecting against here.
  const integrity = verifyBackupIntegrity(rawBackup);
  if (!integrity.ok) {
    return res.status(400).json({ error: integrity.reason });
  }

  const titles = readBackupMediaTypes(format.backup);
  if (!titles.ok) {
    return res.status(400).json({ error: titles.error });
  }
  const backup: Record<string, any> = withoutSeasonZeroPositions(titles.backup);
  if (
    Array.isArray(backup.shows) &&
    backup.shows.some((show: any) => show?.rating !== undefined && !isValidRating(show.rating))
  ) {
    return res
      .status(400)
      .json({ error: fillMessage(SHARED_MESSAGES.backupRatingInvalid, { maxRating: MAX_RATING }) });
  }
  // A show without a status is added as watching and merged keeping its own,
  // as Flutter's restore does.
  if (
    Array.isArray(backup.shows) &&
    backup.shows.some((show: any) => show?.status != null && !isShowStatus(show.status))
  ) {
    return res.status(400).json({
      error: fillMessage(SHARED_MESSAGES.backupStatusInvalid, {
        statuses: SHOW_STATUSES.join(", "),
      }),
    });
  }

  const {
    type,
    shows: rawShows = [],
    recommendations = [],
    contacts = [],
    recommenders = [],
    episodeMarks = [],
    profile,
    instanceId: incomingInstanceId,
  } = backup;
  const showsOnly = type === "mytv-backup-shows";
  // A profile backup's shows are read as Flutter's device restore reads
  // them (`ShowPayloadHelper.asStringValue`): title and service trimmed, a
  // blank service as none, and a show without a title skipped, so both
  // restores give the same rows.
  const shows = (Array.isArray(rawShows) ? rawShows : []).flatMap((show: any) => {
    const title = typeof show?.title === "string" ? show.title.trim() : "";
    if (!title) return [];
    const service = typeof show.service === "string" ? show.service.trim() : "";
    return [{ ...show, title, service: service || null }];
  });

  // Full server backup is its own beast — every table, every
  // profile. Branches early so the per-profile pipeline below
  // doesn't have to special-case the multi-profile shape.
  if (type === "mytv-backup-full") {
    // Source rows use the household scope id where a profile id would go,
    // so a profile with that id would own the household's sources. Profile
    // creation refuses it; an edited backup could carry it.
    if (
      Array.isArray(backup.profiles) &&
      backup.profiles.some((p: any) => p?.id === HOUSEHOLD_SOURCE_SCOPE_ID)
    ) {
      return res.status(400).json({ error: "This backup has a profile with a reserved id." });
    }
    try {
      const result = importFullBackup(backup, strategy);
      if (strategy === "replace") compactDatabase();
      // A Replace with another system's backup leaves this server holding
      // that system's data, so it becomes a new system with a new id;
      // devices that knew it ask before switching (server/instance.ts).
      // A backup without an id cannot be shown to be from elsewhere.
      const newSystem =
        strategy === "replace" &&
        typeof incomingInstanceId === "string" &&
        incomingInstanceId !== getInstanceId();
      if (newSystem) {
        setInstanceId(crypto.randomUUID());
        refreshMdnsAnnouncement();
      }
      // The devices that used the restored data trust the root it names, from this system or
      // another; this server's Caddy having a different one is then a change to report
      // (server/caddyRootChange.ts). A Merge does not move the household here, so keeps this one.
      if (strategy === "replace" && isCaddyRootFingerprint(backup.caddyRootSha256)) {
        rememberCaddyRoot(backup.caddyRootSha256);
      }
      return res.json({ success: true, ...result, instanceChanged: newSystem });
    } catch (e: any) {
      console.error("[ERROR] Import Full Backup:", e);
      return res.status(500).json({ error: e.message });
    }
  }

  try {
    db.transaction(() => {
      const sourceLists = showsOnly
        ? []
        : restoreSourceLists(
            backupSourceLists(backup),
            usesHouseholdSources(req.profileId),
            req.profileId,
          );

      // Replace makes the backup the truth for what it carries, and
      // touches nothing else: a shows-only backup replaces the shows, a
      // complete one also the profile's sources, recommendations and
      // friends. Devices learn of it
      // through the raised sync generations.
      if (strategy === "replace") {
        db.prepare("DELETE FROM shows WHERE profileId = ?").run(req.profileId);
        if (!showsOnly) {
          for (const { scopeId } of sourceLists) {
            db.prepare("DELETE FROM sources WHERE profileId = ?").run(scopeId);
            if (scopeId === HOUSEHOLD_SOURCE_SCOPE_ID) {
              raiseSyncGeneration(HOUSEHOLD_SOURCE_SCOPE_ID);
            }
          }
          db.prepare("DELETE FROM recommendations WHERE profileId = ?").run(req.profileId);
          db.prepare("DELETE FROM contacts WHERE profileId = ?").run(req.profileId);
        }
        raiseSyncGeneration(req.profileId);
      }

      if (strategy === "recommendations") {
        const importedAt = Date.now();
        // The name means a friend when exactly one friend has it, as the
        // "Recommended by" field and the conversion of old text decide.
        const friend = matchFriendByName(
          importName,
          db
            .prepare("SELECT id, name FROM contacts WHERE profileId = ?")
            .all(req.profileId) as Array<Pick<ContactRow, "id" | "name">>,
        );
        const addRecommender = (recommendationId: string) =>
          insertRecommender({
            profileId: req.profileId,
            parentKind: "recommendation",
            parentId: recommendationId,
            contactId: friend?.id ?? null,
            name: importName,
            createdAt: importedAt,
          });

        for (const show of shows) {
          if (!show.tmdbId) continue;
          const existingShow = db
            .prepare("SELECT id FROM shows WHERE profileId = ? AND mediaType = ? AND tmdbId = ?")
            .get(req.profileId, show.mediaType, show.tmdbId) as Pick<ShowRow, "id"> | undefined;
          if (existingShow) continue;

          const existingRec = db
            .prepare(
              "SELECT id FROM recommendations WHERE profileId = ? AND mediaType = ? AND tmdbId = ?",
            )
            .get(req.profileId, show.mediaType, show.tmdbId) as
            Pick<RecommendationRow, "id"> | undefined;
          if (existingRec) {
            addRecommender(existingRec.id);
            continue;
          }

          const recId = crypto.randomUUID();
          insertRecommendation({
            id: recId,
            profileId: req.profileId,
            title: show.title,
            notes: show.comments || "",
            service: show.service,
            mediaType: show.mediaType,
            tmdbId: show.tmdbId,
            posterUrl: show.posterUrl,
            createdAt: importedAt,
            updatedAt: importedAt,
          });
          addRecommender(recId);
        }
        return; // Stop here, don't import the rest
      }

      // Each backup row's id here, for the recommender rows that name it.
      const idsHere: RestoredIds = {
        show: new Map(),
        recommendation: new Map(),
        contact: new Map(),
      };

      // Migrate shows (additive or replace)
      const handEnteredMatches =
        strategy === "additive"
          ? matchHandEnteredTitles(
              shows,
              db
                .prepare(
                  "SELECT id, title, mediaType, tmdbId, updatedAt FROM shows WHERE profileId = ?",
                )
                .all(req.profileId) as Pick<
                ShowRow,
                "id" | "title" | "mediaType" | "tmdbId" | "updatedAt"
              >[],
            )
          : new Map();
      for (const show of shows) {
        if (strategy === "additive") {
          const existing =
            show.tmdbId == null
              ? handEnteredMatches.get(show)
              : (db
                  .prepare(
                    "SELECT id, updatedAt FROM shows WHERE profileId = ? AND mediaType = ? AND tmdbId = ?",
                  )
                  .get(req.profileId, show.mediaType, show.tmdbId) as
                  Pick<ShowRow, "id" | "updatedAt"> | undefined);
          if (existing) {
            if (show.id) idsHere.show.set(show.id, existing.id);
            // Ensure we use timestamps for comparison. If backup is older, skip.
            const existingTime = existing.updatedAt ?? 0;
            const newTime = show.updatedAt ?? Date.now();

            if (newTime > existingTime) {
              mergeBackupShow(existing.id, req.profileId, show, newTime);
            }
            continue;
          }
        }

        // If replace, or additive and it's missing. A show under a new id
        // starts its own progress versions, as on a device restore.
        const newShowId = crypto.randomUUID();
        if (show.id) idsHere.show.set(show.id, newShowId);
        insertBackupShow({
          ...show,
          id: newShowId,
          profileId: req.profileId,
          progressVersion: undefined,
        });
      }

      for (const { scopeId, rows } of sourceLists) {
        restoreSources(scopeId, rows, strategy);
      }

      // Migrate recommendations
      const handEnteredRecs =
        strategy === "additive"
          ? matchHandEnteredTitles(
              recommendations,
              db
                .prepare(
                  "SELECT id, title, mediaType, tmdbId FROM recommendations WHERE profileId = ?",
                )
                .all(req.profileId) as Pick<
                RecommendationRow,
                "id" | "title" | "mediaType" | "tmdbId"
              >[],
            )
          : new Map();
      for (const rec of recommendations) {
        if (strategy === "additive") {
          const existing =
            rec.tmdbId == null
              ? handEnteredRecs.get(rec)
              : (db
                  .prepare(
                    "SELECT id FROM recommendations WHERE profileId = ? AND mediaType = ? AND tmdbId = ?",
                  )
                  .get(req.profileId, rec.mediaType, rec.tmdbId) as
                  Pick<RecommendationRow, "id"> | undefined);
          if (existing) {
            if (rec.id) idsHere.recommendation.set(rec.id, existing.id);
            continue; // Basic additive for recommendations
          }
        }
        const newRecId = crypto.randomUUID();
        if (rec.id) idsHere.recommendation.set(rec.id, newRecId);
        insertBackupRecommendation({ ...rec, id: newRecId, profileId: req.profileId });
      }

      // Migrate contacts. Per-profile import always lands the
      // contact under the *active* profile, regardless of what
      // owning profileId the backup carries — the user is restoring
      // into "this profile," and contacts are now profile-scoped.
      // The friend-id resolution still falls back to a legacy
      // `profileId` field on very old backups (pre-v6, when that
      // column held the friend's id rather than the owner's).
      for (const contact of contacts) {
        if (strategy === "additive") {
          // A friend matches its own row first, so one renamed here
          // since the backup is not added again under its old name.
          const existing = (db
            .prepare("SELECT id FROM contacts WHERE id = ? AND profileId = ?")
            .get(contact.id, req.profileId) ??
            db
              .prepare(
                "SELECT id FROM contacts WHERE profileId = ? AND match_key(name) = match_key(?)",
              )
              .get(req.profileId, contact.name.toLowerCase())) as
            Pick<ContactRow, "id"> | undefined;
          if (existing) {
            if (contact.id) idsHere.contact.set(contact.id, existing.id);
            continue;
          }
        }
        // Pre-v6 backups stored the friend's id in `profileId` and
        // had no `friendProfileId` field. v6+ backups have
        // `friendProfileId`. v12+ backups *also* have `profileId`,
        // but it now means "owning profile" — so check field
        // presence (`in`) rather than truthiness to decide which
        // shape we're looking at.
        const friendId = friendProfileIdFor(
          req.profileId,
          "friendProfileId" in contact ? contact.friendProfileId : contact.profileId,
        );
        const newContactId = crypto.randomUUID();
        if (contact.id) idsHere.contact.set(contact.id, newContactId);
        db.prepare(
          "INSERT INTO contacts (id, profileId, name, friendProfileId, updatedAt) VALUES (?, ?, ?, ?, ?)",
        ).run(newContactId, req.profileId, contact.name, friendId, contact.updatedAt ?? Date.now());
      }

      restoreRecommenders(recommenders, idsHere, () => req.profileId);
      restoreEpisodeMarks(episodeMarks, idsHere, () => req.profileId);

      // A merge leaves the profile's name and picture alone, as its settings.
      if (strategy === "replace" && profile && profile.id === req.profileId) {
        const picture = backupPicture(profile);
        db.prepare(
          "UPDATE profiles SET name = ?, initials = ?, color = COALESCE(?, color) WHERE id = ?",
        ).run(profile.name, picture.initials, picture.color, req.profileId);
      }
      if (strategy === "replace" && !showsOnly) {
        restoreSearchForMatches(req.profileId, backup);
      }
    })();

    if (strategy === "replace") compactDatabase();
    res.json({ success: true, count: shows.length });
  } catch (e: any) {
    console.error("[ERROR] Import Data:", e);
    res.status(500).json({ error: e.message });
  }
});

profileRoute.delete("/api/data", (req, res) => {
  try {
    const sourceScopeId = getSourceScopeId(req.profileId);
    const imagesToClean = profilePosterUrls(req.profileId);

    db.transaction(() => {
      db.prepare("DELETE FROM shows WHERE profileId = ?").run(req.profileId);
      // Wipe sources from the active scope. In household mode this
      // clears the shared list for everyone — matches what "Delete
      // All My Data" promises in the UI.
      db.prepare("DELETE FROM sources WHERE profileId = ?").run(sourceScopeId);
      db.prepare("DELETE FROM recommendations WHERE profileId = ?").run(req.profileId);
      // Contacts are profile-scoped (v12+), so wiping this
      // profile's data includes its friends list.
      db.prepare("DELETE FROM combined_copies WHERE profileId = ?").run(req.profileId);
      db.prepare("DELETE FROM contacts WHERE profileId = ?").run(req.profileId);
      // Devices learn of the wipe through the raised generations.
      raiseSyncGeneration(req.profileId);
      if (sourceScopeId === HOUSEHOLD_SOURCE_SCOPE_ID) {
        raiseSyncGeneration(HOUSEHOLD_SOURCE_SCOPE_ID);
      }
    })();

    compactDatabase();
    imagesToClean.forEach(cleanupCachedImage);

    res.json({ success: true });
  } catch (e: any) {
    console.error("[ERROR] Delete Data:", e);
    res.status(500).json({ error: e.message });
  }
});

// A profile backup's source lists: `sources` is the list the profile used,
// the household's while it used that (its row's `useHouseholdSources`), and
// `ownSources` is then its own. A backup from before profiles chose has no
// own list while it shared.
export function backupSourceLists(backup: Record<string, any>): {
  own?: unknown[];
  household?: unknown[];
} {
  const sources = Array.isArray(backup.sources) ? backup.sources : [];
  if (backupFlag(backup.profile?.useHouseholdSources) === 0) return { own: sources };
  return {
    own: Array.isArray(backup.ownSources) ? backup.ownSources : undefined,
    household: sources,
  };
}

// Where a profile restore writes each of the backup's lists, keeping the
// target's choice of list: the own list into the profile's, the household
// list into the household's when the target uses it. A target using its own
// list takes the household list when the backup has no own list.
export function restoreSourceLists(
  lists: { own?: unknown[]; household?: unknown[] },
  targetUsesHousehold: boolean,
  profileId: string,
): Array<{ scopeId: string; rows: any[] }> {
  if (!targetUsesHousehold) {
    const own = lists.own ?? lists.household;
    return own ? [{ scopeId: profileId, rows: own }] : [];
  }
  return [
    ...(lists.own ? [{ scopeId: profileId, rows: lists.own }] : []),
    ...(lists.household ? [{ scopeId: HOUSEHOLD_SOURCE_SCOPE_ID, rows: lists.household }] : []),
  ];
}

// Restores one list's sources into [scopeId], under new ids.
function restoreSources(scopeId: string, sources: any[], strategy: string): void {
  restoreSourceRows(
    sources,
    strategy,
    () => scopeId,
    () => crypto.randomUUID(),
  );
}

// Restores a backup's sources, each into the list [scopeOf] names and
// under the id [newId] gives it, keeping one source per name in a list.
// Merge rules:
//   - target wins on conflict (same name in the list, ignoring case),
//     including suspendedAt/isActive — the target system has
//     more current information.
//   - sources only in the backup are inserted with the
//     backup's suspendedAt/isActive preserved.
// Replace emptied the lists first, so only the backup's own earlier
// same-named source can match. A source skipped for another takes its
// id, so "Same as" / "Provided by" links follow it there; a link that
// would point a source at itself is dropped.
function restoreSourceRows(
  sources: any[],
  strategy: string,
  scopeOf: (src: any) => string,
  newId: (src: any) => string,
): void {
  const sourceIds = new Map<string, string>();
  const sourcesToInsert: Array<{ src: any; id: string; scopeId: string }> = [];
  const plannedByName = new Map<string, string>();
  for (const src of sources) {
    if (typeof src?.name !== "string") continue;
    const scopeId = scopeOf(src);
    const nameKey = `${scopeId}\u0000${matchKey(src.name)}`;
    const existing =
      strategy === "additive"
        ? (db
            .prepare(
              "SELECT id FROM sources WHERE profileId = ? AND match_key(name) = match_key(?)",
            )
            .get(scopeId, src.name) as Pick<SourceRow, "id"> | undefined)
        : undefined;
    const existingId = existing?.id ?? plannedByName.get(nameKey);
    if (existingId) {
      if (src.id) sourceIds.set(src.id, existingId);
      continue;
    }
    const id = newId(src);
    if (src.id) sourceIds.set(src.id, id);
    plannedByName.set(nameKey, id);
    sourcesToInsert.push({ src, id, scopeId });
  }

  for (const { src, id, scopeId } of sourcesToInsert) {
    const link = (target: unknown) => {
      const remapped = remapSourceLink(target, sourceIds);
      return remapped === id ? null : remapped;
    };
    insertBackupSource({
      ...src,
      id,
      profileId: scopeId,
      aliasForSourceId: link(src.aliasForSourceId),
      providedBySourceId: link(src.providedBySourceId),
    });
  }
}

// A backup's Search for Matches, from its profile row; none in a backup
// whose profile has no setting.
export function backupSearchForMatches(backup: Record<string, any>): 0 | 1 | undefined {
  const flag = backup.profile?.searchForMatches;
  return flag === undefined || flag === null ? undefined : backupFlag(flag);
}

// Replace takes the backup's Search for Matches, logged as an edit so the
// profile's devices pull it.
function restoreSearchForMatches(profileId: string, backup: Record<string, any>): void {
  const value = backupSearchForMatches(backup);
  const current = db
    .prepare("SELECT searchForMatches FROM profiles WHERE id = ?")
    .get(profileId) as Pick<ProfileRow, "searchForMatches"> | undefined;
  if (value === undefined || !current || current.searchForMatches === value) return;
  const editedAt = Date.now();
  db.prepare("UPDATE profiles SET searchForMatches = ? WHERE id = ?").run(value, profileId);
  recordFieldEdits(profileId, "profile", profileId, ["searchForMatches"], editedAt);
  recordServerSyncOperation({
    profileId,
    entityType: "profile",
    entityId: profileId,
    action: "update",
    payload: { id: profileId, searchForMatches: value === 1, updatedAt: editedAt },
    createdAt: editedAt,
  });
}

// --- Full server backup import ---
//
// Replace strategy: wipe every row across every
// table, then re-insert from the backup *preserving original ids*
// (profile / source / show / etc). Preserving ids matters because
// FK references between tables (shows.profileId, sources.profileId,
// recommenders.parentId, etc.) are by id — minting fresh ones
// would break the graph.
//
// Additive strategy: match each backup profile against the target
// by id. If found, run the per-profile additive merge for that
// profile's shows / sources / recommendations
// (mirroring the per-profile import rules above). If not found,
// insert the profile row + every row that references it verbatim.
// Contacts follow target-wins-on-conflict semantics; share cross-references
// (sent/received/pending recs) use INSERT OR IGNORE because their
// PKs already enforce uniqueness. Recommender rows follow their
// show, recommendation and friend to the row each matched.
//
// Both strategies run inside a single db.transaction() so a
// partway failure doesn't leave the database half-restored.
function importFullBackup(
  payload: any,
  strategy: "replace" | "additive",
): { profilesProcessed: number } {
  const profiles: any[] = Array.isArray(payload.profiles) ? payload.profiles : [];
  const shows: any[] = Array.isArray(payload.shows) ? payload.shows : [];
  const sources: any[] = Array.isArray(payload.sources) ? payload.sources : [];
  const recommendations: any[] = Array.isArray(payload.recommendations)
    ? payload.recommendations
    : [];
  const contacts: any[] = Array.isArray(payload.contacts) ? payload.contacts : [];
  const recommenders: any[] = Array.isArray(payload.recommenders) ? payload.recommenders : [];
  const episodeMarks: any[] = Array.isArray(payload.episodeMarks) ? payload.episodeMarks : [];
  const receivedRecommendations: any[] = Array.isArray(payload.receivedRecommendations)
    ? payload.receivedRecommendations
    : [];
  const sentRecommendations: any[] = Array.isArray(payload.sentRecommendations)
    ? payload.sentRecommendations
    : [];
  const pendingRecommendations: any[] = Array.isArray(payload.pendingRecommendations)
    ? payload.pendingRecommendations
    : [];
  const privateProfiles: any[] = Array.isArray(payload.privateProfiles)
    ? payload.privateProfiles
    : [];
  const privateHouseholdUsers: any[] = Array.isArray(payload.privateHouseholdUsers)
    ? payload.privateHouseholdUsers
    : [];
  // Registrations are kept so the sends waiting with them still name their
  // sender and recipient; a device that still has the profile registers it
  // again anyway. One whose id is now a household profile is left out.
  const insertPrivateProfile = (r: any) =>
    db
      .prepare(
        `INSERT OR IGNORE INTO private_profiles (id, name, initials, color, ownerDeviceName, takenLocalBy, registeredAt)
         SELECT ?, ?, ?, ?, ?, ?, ? WHERE NOT EXISTS (SELECT 1 FROM profiles WHERE id = ?)`,
      )
      .run(
        r.id,
        r.name,
        r.initials ?? null,
        r.color ?? null,
        r.ownerDeviceName ?? null,
        r.takenLocalBy ?? null,
        r.registeredAt ?? Date.now(),
        r.id,
      );
  // The copies using the household list, which goes when nothing does. One
  // whose registration was left out goes with it.
  const insertPrivateHouseholdUser = (r: any) =>
    db
      .prepare(
        `INSERT OR IGNORE INTO private_household_users (privateProfileId, deviceId)
         SELECT ?, ? WHERE EXISTS (SELECT 1 FROM private_profiles WHERE id = ?)`,
      )
      .run(r.privateProfileId, r.deviceId, r.privateProfileId);

  const exportedAt = typeof payload.exportedAt === "number" ? payload.exportedAt : Date.now();
  const insertProfile = (p: any) => {
    const shared = backupFlag(p.useHouseholdSources) === 1;
    db.prepare(
      `
      INSERT INTO profiles (id, name, initials, color, ownerKind, ownerDeviceId, ownerDeviceName, createdAt, useHouseholdSources, householdJoinedAt, searchForMatches)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    `,
    ).run(
      p.id,
      p.name,
      backupPicture(p).initials,
      backupPicture(p).color,
      p.ownerKind === "device" ? "device" : "server",
      p.ownerDeviceId || null,
      p.ownerDeviceName || null,
      p.createdAt ?? Date.now(),
      shared ? 1 : 0,
      shared ? (typeof p.householdJoinedAt === "number" ? p.householdJoinedAt : exportedAt) : null,
      p.searchForMatches == null ? 1 : backupFlag(p.searchForMatches),
    );
  };

  db.transaction(() => {
    if (strategy === "replace") {
      // Every profile the restore replaces or removes, and the household
      // source list, get a new sync generation so their devices learn of
      // it. A removed profile's devices also find it gone on their next
      // sync, and its remaining rows (its sync log and devices) go.
      const restoredProfileIds = new Set(
        profiles.map((p) => p.id).filter((id): id is string => typeof id === "string"),
      );
      const currentProfileIds = (
        db.prepare("SELECT id FROM profiles").all() as Array<{ id: string }>
      ).map((p) => p.id);
      for (const profileId of new Set([...currentProfileIds, ...restoredProfileIds])) {
        raiseSyncGeneration(profileId);
      }
      raiseSyncGeneration(HOUSEHOLD_SOURCE_SCOPE_ID);
      for (const profileId of currentProfileIds) {
        if (!restoredProfileIds.has(profileId)) deleteProfileRows(profileId);
      }

      // The schema has no foreign keys, so order doesn't matter: wipe
      // everything, then bulk-insert.
      for (const table of Object.values(FULL_BACKUP_TABLES)) {
        db.prepare(`DELETE FROM ${table}`).run();
      }

      for (const p of profiles) insertProfile(p);
      for (const s of shows) insertBackupShow(s);
      restoreSourceRows(
        sources,
        "replace",
        (src) => src.profileId,
        (src) => src.id,
      );
      for (const r of recommendations) insertBackupRecommendation(r);
      for (const c of contacts) insertContactRaw(c);
      // Every row keeps its id, so the backup's rows name them as they are.
      const sameIds = {
        show: { get: (id: string) => id },
        recommendation: { get: (id: string) => id },
        contact: { get: (id: string) => id },
      } as unknown as RestoredIds;
      restoreRecommenders(recommenders, sameIds, (r) => r.profileId);
      restoreEpisodeMarks(episodeMarks, sameIds, (r) => r.profileId);
      for (const r of receivedRecommendations) {
        db.prepare(
          "INSERT OR IGNORE INTO received_recommendations (id, profileId, mediaType, tmdbId, contactId, receivedAt, friendProfileId, title) VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
        ).run(
          r.id,
          r.profileId,
          r.mediaType,
          r.tmdbId ?? null,
          r.contactId,
          r.receivedAt ?? Date.now(),
          r.friendProfileId ?? null,
          r.title ?? null,
        );
      }
      for (const r of sentRecommendations) insertSentRaw(r);
      for (const r of pendingRecommendations) {
        db.prepare(
          "INSERT OR IGNORE INTO pending_recommendations (id, senderProfileId, recipientProfileId, shows, sentAt) VALUES (?, ?, ?, ?, ?)",
        ).run(r.id, r.senderProfileId, r.recipientProfileId, r.shows, r.sentAt ?? Date.now());
      }
      for (const r of privateProfiles) insertPrivateProfile(r);
      for (const r of privateHouseholdUsers) insertPrivateHouseholdUser(r);
      // The household list exists only while a profile uses it.
      dropHouseholdSourcesIfUnused();
      return;
    }

    // Additive: merge per profile, then the share cross-references.
    const existingProfileIds = new Set(
      (db.prepare("SELECT id FROM profiles").all() as Pick<ProfileRow, "id">[]).map((p) => p.id),
    );

    for (const p of profiles) {
      if (!existingProfileIds.has(p.id)) insertProfile(p);
      // existing profile rows are not modified — target wins on
      // profile metadata (name, picture, etc.).
    }

    // Each backup row's id here: its own, or that of the row it matched.
    const idsHere: RestoredIds = {
      show: new Map(),
      recommendation: new Map(),
      contact: new Map(),
    };

    // Shows and recommendations match as in the per-profile Merge: by TMDB
    // title, and one without a TMDB id by `matchHandEnteredTitles`, within
    // its profile.
    const matchHandEntered = (table: "shows" | "recommendations", rows: any[]) => {
      type Here = Pick<ShowRow, "id" | "title" | "mediaType" | "tmdbId" | "updatedAt">;
      const matches = new Map<any, Here>();
      for (const profileId of new Set(rows.map((row) => row.profileId))) {
        const here = db
          .prepare(
            `SELECT id, title, mediaType, tmdbId, updatedAt FROM ${table} WHERE profileId = ?`,
          )
          .all(profileId) as Here[];
        const pairs = matchHandEnteredTitles(
          rows.filter((row) => row.profileId === profileId),
          here,
        );
        for (const [row, match] of pairs) matches.set(row, match);
      }
      return matches;
    };
    // A row that matched nothing here is another one even where its id is
    // taken (by a row here that is another title, source or friend, or one
    // in another profile), so it is added under a new id. The inserts
    // never replace a row, so one that missed this would fail the merge
    // rather than overwrite that row.
    const unusedId = (table: "shows" | "sources" | "recommendations" | "contacts", id: string) =>
      db.prepare(`SELECT 1 FROM ${table} WHERE id = ?`).get(id) ? crypto.randomUUID() : id;

    const handEnteredMatches = matchHandEntered("shows", shows);
    for (const show of shows) {
      const existing =
        show.tmdbId == null
          ? handEnteredMatches.get(show)
          : (db
              .prepare(
                "SELECT id, updatedAt FROM shows WHERE profileId = ? AND mediaType = ? AND tmdbId = ?",
              )
              .get(show.profileId, show.mediaType, show.tmdbId) as
              Pick<ShowRow, "id" | "updatedAt"> | undefined);
      if (existing) {
        idsHere.show.set(show.id, existing.id);
        const existingTime = existing.updatedAt ?? 0;
        const newTime = show.updatedAt ?? Date.now();
        if (newTime > existingTime) {
          mergeBackupShow(existing.id, show.profileId, show, newTime);
        }
        continue;
      }
      const id = unusedId("shows", show.id);
      idsHere.show.set(show.id, id);
      insertBackupShow({ ...show, id });
    }

    // Sources keep their ids where they can, as the rows above do; one
    // skipped for a same-named source takes that source's id.
    restoreSourceRows(
      sources,
      "additive",
      (src) => src.profileId,
      (src) => unusedId("sources", src.id),
    );

    const handEnteredRecs = matchHandEntered("recommendations", recommendations);
    for (const rec of recommendations) {
      const existing =
        rec.tmdbId == null
          ? handEnteredRecs.get(rec)
          : (db
              .prepare(
                "SELECT id FROM recommendations WHERE profileId = ? AND mediaType = ? AND tmdbId = ?",
              )
              .get(rec.profileId, rec.mediaType, rec.tmdbId) as
              Pick<RecommendationRow, "id"> | undefined);
      if (existing) {
        idsHere.recommendation.set(rec.id, existing.id);
        continue;
      }
      const id = unusedId("recommendations", rec.id);
      idsHere.recommendation.set(rec.id, id);
      insertBackupRecommendation({ ...rec, id });
    }

    for (const c of contacts) {
      // A friend matches, within its profile, its own row (renamed here
      // since the backup), then one of the same name; the profile's copy
      // wins. The same friend can be on several profiles, so matching
      // never crosses them.
      const existing = (db
        .prepare("SELECT id FROM contacts WHERE id = ? AND profileId = ?")
        .get(c.id, c.profileId) ??
        db
          .prepare("SELECT id FROM contacts WHERE profileId = ? AND match_key(name) = match_key(?)")
          .get(c.profileId, String(c.name || "").toLowerCase())) as
        Pick<ContactRow, "id"> | undefined;
      if (existing) {
        idsHere.contact.set(c.id, existing.id);
        continue;
      }
      const id = unusedId("contacts", c.id);
      idsHere.contact.set(c.id, id);
      insertContactRaw({ ...c, id });
    }

    restoreRecommenders(recommenders, idsHere, (r) => r.profileId);
    restoreEpisodeMarks(episodeMarks, idsHere, (r) => r.profileId);
    for (const r of receivedRecommendations) {
      db.prepare(
        "INSERT OR IGNORE INTO received_recommendations (id, profileId, mediaType, tmdbId, contactId, receivedAt, friendProfileId, title) VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
      ).run(
        r.id,
        r.profileId,
        r.mediaType,
        r.tmdbId ?? null,
        r.contactId,
        r.receivedAt ?? Date.now(),
        r.friendProfileId ?? null,
        r.title ?? null,
      );
    }
    for (const r of sentRecommendations) insertSentRaw(r);
    for (const r of pendingRecommendations) {
      db.prepare(
        "INSERT OR IGNORE INTO pending_recommendations (id, senderProfileId, recipientProfileId, shows, sentAt) VALUES (?, ?, ?, ?, ?)",
      ).run(r.id, r.senderProfileId, r.recipientProfileId, r.shows, r.sentAt ?? Date.now());
    }
    for (const r of privateProfiles) insertPrivateProfile(r);
    for (const r of privateHouseholdUsers) insertPrivateHouseholdUser(r);
    dropHouseholdSourcesIfUnused();
  })();

  return { profilesProcessed: profiles.length };
}

// A Merge's update of a show from the backup's newer copy. A position it
// moves raises progressVersion, as every other position write does, so a
// progress edit queued offline before the restore is judged against it
// rather than winding the restored position back.
function mergeBackupShow(id: string, profileId: string, show: any, editedAt: number): void {
  db.prepare(
    `
    UPDATE shows
       SET progressVersion = CASE
             WHEN currentSeason IS ? AND currentEpisode IS ? THEN progressVersion
             ELSE progressVersion + 1
           END,
           currentSeason = ?, currentEpisode = ?, status = COALESCE(?, status), rating = ?, suggestToOthers = ?, comments = ?, lastWatchedAt = ?, updatedAt = ?,
           isArchived = ?, lastAcknowledgedEpisode = ?, watchingSpecials = ?
     WHERE id = ?
  `,
  ).run(
    show.currentSeason,
    show.currentEpisode,
    show.currentSeason,
    show.currentEpisode,
    show.status,
    show.rating,
    backupFlag(show.suggestToOthers),
    show.comments,
    show.lastWatchedAt,
    show.updatedAt ?? Date.now(),
    show.isArchived,
    show.lastAcknowledgedEpisode,
    backupFlag(show.watchingSpecials),
    id,
  );
  recordFieldEdits(profileId, "show", id, MERGED_SHOW_FIELDS, editedAt);
  offerEditedDetails("shows", id, profileId, show);
}

// --- Backup rows, as both importers insert them ---
// The full importer keeps the backup's ids (so references between rows in
// the backup stay valid after the restore), except where a merge finds one
// taken; the per-profile importer passes new ones, because it always
// inserts into the active profile, where there's no graph to preserve. An
// insert whose id is taken fails the restore rather than replace that row.

function insertBackupShow(s: any): void {
  insertShow({
    id: s.id,
    profileId: s.profileId,
    title: s.title,
    service: s.service,
    mediaType: s.mediaType,
    tmdbId: s.tmdbId,
    currentSeason: s.currentSeason,
    currentEpisode: s.currentEpisode,
    progressVersion: s.progressVersion,
    status: s.status,
    posterUrl: s.posterUrl,
    nextEpisodeReleaseDate: s.nextEpisodeReleaseDate,
    lastAiredDate: s.lastAiredDate,
    totalSeasons: s.totalSeasons,
    totalEpisodes: s.totalEpisodes,
    tmdbData: s.tmdbData,
    isArchived: s.isArchived,
    lastAcknowledgedEpisode: s.lastAcknowledgedEpisode,
    rating: s.rating,
    suggestToOthers: backupFlag(s.suggestToOthers),
    comments: s.comments,
    lastWatchedAt: s.lastWatchedAt,
    createdAt: s.createdAt,
    updatedAt: s.updatedAt,
    availableSince: s.availableSince,
    watchingSpecials: backupFlag(s.watchingSpecials),
  });
}

// Where a "Same as" / "Provided by" link points after an import, given
// each backup source id's id on this server. A link to a source the
// backup does not hold is dropped rather than left pointing at nothing.
function remapSourceLink(link: unknown, sourceIds: Map<string, string>): string | null {
  return typeof link === "string" && link ? (sourceIds.get(link) ?? null) : null;
}

function insertBackupSource(s: any): void {
  insertSource({
    id: s.id,
    profileId: s.profileId,
    name: s.name,
    type: readSourceType(s.type) ?? "streaming",
    isActive: s.isActive,
    networkName: s.networkName || null,
    aliasForSourceId: s.aliasForSourceId || null,
    providedBySourceId: s.providedBySourceId || null,
    suspendedAt: s.suspendedAt || null,
    detailsVersion: s.detailsVersion || null,
    availabilityVersion: s.availabilityVersion || null,
    relationshipVersion: s.relationshipVersion || null,
    updatedAt: s.updatedAt,
  });
}

function insertBackupRecommendation(r: any): void {
  insertRecommendation({
    id: r.id,
    profileId: r.profileId,
    title: r.title,
    notes: r.notes,
    service: r.service,
    mediaType: r.mediaType,
    tmdbId: r.tmdbId,
    posterUrl: r.posterUrl,
    tmdbData: typeof r.tmdbData === "string" ? r.tmdbData : null,
    createdAt: r.createdAt,
    updatedAt: r.updatedAt,
  });
}

function insertContactRaw(c: any): void {
  // The full importer preserves owning `profileId` from the
  // backup verbatim (the row already targets the right profile).
  // Friend-id resolution disambiguates the v12+ format from the
  // legacy pre-v6 format where `profileId` meant the friend.
  const isLegacyFormat = !("friendProfileId" in c);
  const owningProfileId = isLegacyFormat ? null : (c.profileId ?? null);
  const friendId = friendProfileIdFor(
    owningProfileId,
    isLegacyFormat ? c.profileId : c.friendProfileId,
  );
  db.prepare(
    `
    INSERT INTO contacts
    (id, profileId, name, friendProfileId, updatedAt)
    VALUES (?, ?, ?, ?, ?)
  `,
  ).run(c.id, owningProfileId, c.name, friendId, c.updatedAt ?? Date.now());
}

export default router;

// A backup's picture fields, by the server's rules; one that breaks them
// (an edited file) is dropped, leaving the default, rather than refusing
// the whole restore over a picture.
// A backup's flag may be 0/1 (the server's export) or a boolean (Flutter's).
function backupFlag(value: unknown): 0 | 1 {
  return value === true || value === 1 ? 1 : 0;
}

function backupPicture(profile: { initials?: unknown; color?: unknown }): {
  initials: string | null;
  color: string | null;
} {
  return {
    initials:
      typeof profile.initials === "string" ? (normalizeInitials(profile.initials) ?? null) : null,
    color: typeof profile.color === "string" ? (normalizeColor(profile.color) ?? null) : null,
  };
}

// Where each backup show, recommendation and friend id points after an
// import: the row it was inserted as, or the profile's row it matched.
interface RestoredIds {
  show: Map<string, string>;
  recommendation: Map<string, string>;
  contact: Map<string, string>;
}

// A backup's episode marks, pointed at their show's id after the import. One
// whose show the import left out is dropped, and the newest edit of each mark
// wins, whichever copy of the show did.
function restoreEpisodeMarks(
  rows: unknown,
  idsHere: RestoredIds,
  owner: (row: any) => unknown,
): void {
  for (const row of Array.isArray(rows) ? rows : []) {
    const mark = readEpisodeMark(row);
    if (!mark) continue;
    const showId = idsHere.show.get(mark.showId);
    const profileId = owner(row);
    if (!showId || typeof profileId !== "string" || !hasMarkedShow(profileId, showId)) continue;
    storeEpisodeMark(profileId, { ...mark, showId });
  }
}

// A backup's recommender rows, pointed at their parent's and friend's ids
// after the import. A row whose parent the import left out is dropped. A
// friend the backup does not carry, as in a shows-only backup, stays
// linked when the profile still has them, and is otherwise left as the
// name. The id is derived again, because the parent's may have changed,
// unless nothing it names moved, and a row the profile already has is left
// alone.
function restoreRecommenders(
  rows: unknown,
  idsHere: RestoredIds,
  owner: (row: any) => unknown,
): void {
  for (const row of Array.isArray(rows) ? rows : []) {
    if (!row || typeof row !== "object") continue;
    const r = row as Record<string, any>;
    if (!isRecommenderParentKind(r.parentKind) || typeof r.parentId !== "string") continue;
    if (typeof r.name !== "string") continue;
    const parentId = idsHere[r.parentKind].get(r.parentId);
    const profileId = owner(r);
    if (!parentId || typeof profileId !== "string") continue;
    const parentTable = r.parentKind === "show" ? "shows" : "recommendations";
    if (
      !db
        .prepare(`SELECT 1 FROM ${parentTable} WHERE id = ? AND profileId = ?`)
        .get(parentId, profileId)
    ) {
      continue;
    }
    const contactId =
      typeof r.contactId === "string" && r.contactId
        ? (idsHere.contact.get(r.contactId) ?? r.contactId)
        : null;
    // A row whose parent and friend kept their ids keeps its own, which
    // may name a friend deleted since.
    const keepsId =
      typeof r.id === "string" && parentId === r.parentId && contactId === (r.contactId || null);
    insertRecommender({
      profileId,
      parentKind: r.parentKind,
      parentId,
      contactId,
      name: r.name,
      createdAt: typeof r.createdAt === "number" ? r.createdAt : undefined,
      id: keepsId ? r.id : undefined,
    });
  }
}

// A sent row from a backup. A row missing what the table needs is
// dropped.
function insertSentRaw(r: any): void {
  if (!r?.id || !r.profileId || !r.friendProfileId || !r.title) return;
  db.prepare(
    "INSERT OR IGNORE INTO sent_recommendations (id, profileId, friendProfileId, mediaType, tmdbId, title, sentAt) VALUES (?, ?, ?, ?, ?, ?, ?)",
  ).run(
    r.id,
    r.profileId,
    r.friendProfileId,
    r.mediaType,
    r.tmdbId ?? null,
    r.title,
    r.sentAt ?? Date.now(),
  );
}
