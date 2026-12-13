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
//                         tmdbId) / lowercase-name match (a show
//                         without a tmdbId by row id, then title of
//                         the same media type:
//                         `matchHandEnteredShows`); compares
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
//     says which (`useHouseholdSources`). The payload also carries a
//     `settings` object (showRecommendations); only a full server backup
//     restores it, because the setting belongs to the whole account.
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
//     target's on a merge.
//
// `/api/export/recommendations` is a share code (server/services/share.ts)
// of the user's whole library rather than a hand-picked selection.

import { apiRouter } from "../apiRouter";
import crypto from "crypto";
import { compactDatabase, db } from "../db";
import { LATEST_SCHEMA_VERSION } from "../../database-migrations";
import { BACKUP_FORMAT_VERSION, readBackupMediaTypes, upgradeBackupFormat } from "../backupFormat";
import { authMiddleware, type AuthedRequest } from "../auth";
import { cleanupCachedImage } from "../imageCache";
import { buildShareCode } from "../services/share";
import { computeIntegrityHash } from "../integrityHash";
import { raiseSyncGeneration } from "../services/syncGenerations";
import { deleteProfileRows } from "../services/profileDeletion";
import {
  getAccountSetting,
  getSourceScopeId,
  HOUSEHOLD_SOURCE_SCOPE_ID,
  usesHouseholdSources,
} from "../sourceScope";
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
  "posterUrl",
  "rating",
  "suggestToOthers",
  "comments",
  "lastWatchedAt",
  "totalSeasons",
  "totalEpisodes",
  "tmdbData",
  "isArchived",
  "lastAcknowledgedEpisode",
  "watchingSpecials",
];

const router = apiRouter();

interface BackupSettings {
  showRecommendations?: boolean;
}

function readAccountSettings(accountId: string): Required<BackupSettings> {
  return {
    showRecommendations: getAccountSetting<boolean>(accountId, "showRecommendations", true),
  };
}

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

router.get("/api/export", authMiddleware, (req: AuthedRequest, res) => {
  try {
    const type = req.query.type; // 'shows' | 'all' | 'full'
    const accountId = req.accountId!;
    const instanceId = getInstanceId();

    if (type === "full") {
      // "Full" is a server-wide snapshot: every profile, every
      // account-scoped row, every share cross-reference. Restoring
      // it overwrites everything. That is acceptable because the
      // whole server belongs to one household.
      const snapshot = db.transaction(() => ({
        profiles: db.prepare("SELECT * FROM profiles").all(),
        shows: db.prepare("SELECT * FROM shows").all(),
        sources: db.prepare("SELECT * FROM sources").all(),
        recommendations: db.prepare("SELECT * FROM recommendations").all(),
        contacts: db.prepare("SELECT * FROM contacts").all(),
        accountSettings: db.prepare("SELECT * FROM account_settings").all(),
        recommenders: db.prepare("SELECT * FROM recommenders").all(),
        episodeMarks: db.prepare("SELECT * FROM episode_marks").all(),
        receivedRecommendations: db.prepare("SELECT * FROM received_recommendations").all(),
        sentRecommendations: db.prepare("SELECT * FROM sent_recommendations").all(),
        pendingRecommendations: db.prepare("SELECT * FROM pending_recommendations").all(),
        privateProfiles: db.prepare("SELECT * FROM private_profiles").all(),
      }))();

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

    const shows = db.prepare("SELECT * FROM shows WHERE profileId = ?").all(req.profileId);

    if (type === "shows") {
      const payloadId = accountId === "local" ? req.profileId : accountId;
      const payload = {
        type: "mytv-backup-shows",
        backupFormat: BACKUP_FORMAT_VERSION,
        schemaVersion: LATEST_SCHEMA_VERSION,
        exportedAt: Date.now(),
        instanceId,
        serverName: getServerName(),
        mdnsName: getMdnsName(),
        userId: payloadId,
        accountId,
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
        episodeMarks: profileEpisodeMarks(accountId, req.profileId),
        profile: null,
        settings: readAccountSettings(accountId),
      };
      res.json({ ...payload, integrityHash: computeIntegrityHash(payload) });
      return;
    }

    const sourceScopeId = getSourceScopeId(accountId, req.profileId);
    const sources = db.prepare("SELECT * FROM sources WHERE profileId = ?").all(sourceScopeId);
    const ownSources =
      sourceScopeId === HOUSEHOLD_SOURCE_SCOPE_ID
        ? db.prepare("SELECT * FROM sources WHERE profileId = ?").all(req.profileId)
        : undefined;
    const recommendations = db
      .prepare("SELECT * FROM recommendations WHERE profileId = ?")
      .all(req.profileId);
    const contacts = db.prepare("SELECT * FROM contacts WHERE profileId = ?").all(req.profileId);
    const recommenders = db
      .prepare("SELECT * FROM recommenders WHERE profileId = ?")
      .all(req.profileId);

    const profile = db.prepare("SELECT * FROM profiles WHERE id = ?").get(req.profileId) || null;

    const payloadId = req.profileId;

    const payload = {
      type: "mytv-backup-all",
      backupFormat: BACKUP_FORMAT_VERSION,
      schemaVersion: LATEST_SCHEMA_VERSION,
      exportedAt: Date.now(),
      instanceId,
      serverName: getServerName(),
      mdnsName: getMdnsName(),
      userId: payloadId,
      accountId,
      profileId: req.profileId,
      shows,
      sources,
      ...(ownSources ? { ownSources } : {}),
      recommendations,
      contacts,
      recommenders,
      episodeMarks: profileEpisodeMarks(accountId, req.profileId),
      profile,
      settings: readAccountSettings(accountId),
    };
    res.json({ ...payload, integrityHash: computeIntegrityHash(payload) });
  } catch (e: any) {
    console.error("[ERROR] Export Data:", e);
    res.status(500).json({ error: e.message });
  }
});

router.post("/api/export/recommendations", authMiddleware, (req: AuthedRequest, res) => {
  try {
    const user = db.prepare("SELECT id, name FROM profiles WHERE id = ?").get(req.profileId) as
      Pick<ProfileRow, "id" | "name"> | undefined;
    if (!user) return res.status(404).json({ error: "Profile not found." });

    const shows = db
      .prepare("SELECT title, service, mediaType, tmdbId, posterUrl FROM shows WHERE profileId = ?")
      .all(req.profileId) as Pick<
      ShowRow,
      "title" | "service" | "mediaType" | "tmdbId" | "posterUrl"
    >[];

    // The share code's JSON, without the message around it, because it is
    // saved as a file rather than pasted.
    res.json(
      buildShareCode(req.profileId!, {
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

// Pairs the backup's shows that have no TMDB id with the profile's shows
// that have none, so merging the same backup again updates them instead
// of adding copies. A backup restored into the profile it came from keeps
// its row ids, so those match first; any left over match by title,
// ignoring case and surrounding spaces, among shows of the same media
// type. Each profile show pairs at most once, so two shows sharing a title
// stay two. Flutter's device restore
// pairs them the same way (`_matchHandEnteredShows` in
// `backup_import.dart`), held to `test/fixtures/backup-merge.json`.
export function matchHandEnteredShows<
  B extends { id?: unknown; title?: unknown; mediaType?: unknown; tmdbId?: unknown },
  P extends { id: string; title: string; mediaType: MediaType },
>(backupShows: B[], profileShows: P[]): Map<B, P> {
  const unmatched = backupShows.filter((show) => show.tmdbId == null);
  const available = [...profileShows];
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
  pair((backup, profile) => backup.id === profile.id);
  pair(
    (backup, profile) =>
      (backup.mediaType ?? "tv") === profile.mediaType &&
      titleKey(backup.title) === titleKey(profile.title),
  );
  return matches;
}

// Request body: `{ backup, strategy?, recommenderName? }`. `backup` is
// the exported file untouched; the import options sit beside it so they
// can never change what the integrity hash covers.
router.post("/api/import", authMiddleware, (req: AuthedRequest, res) => {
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
  const accountId = req.accountId!;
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
    try {
      const result = importFullBackup(backup, strategy, accountId);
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
            usesHouseholdSources(accountId, req.profileId!),
            req.profileId!,
          );

      // Replace makes the backup the truth for what it carries, and
      // touches nothing else: a shows-only backup replaces the shows, a
      // complete one also the profile's sources, recommendations and
      // friends. Account settings are left
      // alone, as they are for every profile. Devices learn of it
      // through the raised sync generations.
      if (strategy === "replace") {
        db.prepare("DELETE FROM shows WHERE profileId = ?").run(req.profileId);
        if (!showsOnly) {
          for (const { scopeId } of sourceLists) {
            db.prepare("DELETE FROM sources WHERE userId = ? AND profileId = ?").run(
              accountId,
              scopeId,
            );
            if (scopeId === HOUSEHOLD_SOURCE_SCOPE_ID) {
              raiseSyncGeneration(accountId, HOUSEHOLD_SOURCE_SCOPE_ID);
            }
          }
          db.prepare("DELETE FROM recommendations WHERE profileId = ?").run(req.profileId);
          db.prepare("DELETE FROM contacts WHERE profileId = ?").run(req.profileId);
        }
        raiseSyncGeneration(accountId, req.profileId!);
      }

      if (strategy === "recommendations") {
        const insertRec = db.prepare(`
          INSERT INTO recommendations (id, userId, profileId, title, notes, service, mediaType, tmdbId, posterUrl, createdAt, updatedAt)
          VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        `);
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
            accountId,
            profileId: req.profileId!,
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
          insertRec.run(
            recId,
            accountId,
            req.profileId,
            show.title,
            show.comments || "",
            show.service,
            show.mediaType,
            show.tmdbId,
            show.posterUrl,
            importedAt,
            importedAt,
          );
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
          ? matchHandEnteredShows(
              shows,
              db
                .prepare(
                  "SELECT id, title, mediaType, updatedAt FROM shows WHERE profileId = ? AND tmdbId IS NULL",
                )
                .all(req.profileId) as Pick<ShowRow, "id" | "title" | "mediaType" | "updatedAt">[],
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
              mergeBackupShow(existing.id, req.profileId ?? "", show, newTime);
            }
            continue;
          }
        }

        // If replace, or additive and it's missing:
        const insertStmt = db.prepare(`
          INSERT OR REPLACE INTO shows
          (id, userId, profileId, title, service, mediaType, tmdbId, currentSeason, currentEpisode, status, posterUrl, nextEpisodeReleaseDate, lastAiredDate, totalSeasons, totalEpisodes, tmdbData, isArchived, lastAcknowledgedEpisode, rating, suggestToOthers, comments, lastWatchedAt, createdAt, updatedAt, availableSince, watchingSpecials)
          VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        `);
        const newShowId = crypto.randomUUID();
        if (show.id) idsHere.show.set(show.id, newShowId);
        insertStmt.run(
          newShowId,
          accountId,
          req.profileId,
          show.title,
          show.service,
          show.mediaType,
          show.tmdbId,
          show.currentSeason,
          show.currentEpisode,
          show.status ?? "watching",
          show.posterUrl,
          show.nextEpisodeReleaseDate,
          show.lastAiredDate,
          show.totalSeasons,
          show.totalEpisodes,
          show.tmdbData,
          show.isArchived,
          show.lastAcknowledgedEpisode,
          show.rating,
          backupFlag(show.suggestToOthers),
          show.comments,
          show.lastWatchedAt,
          show.createdAt,
          show.updatedAt ?? Date.now(),
          show.availableSince ?? null,
          backupFlag(show.watchingSpecials),
        );
      }

      for (const { scopeId, rows } of sourceLists) {
        restoreSources(accountId, scopeId, rows, strategy);
      }

      // Migrate recommendations
      for (const rec of recommendations) {
        if (strategy === "additive") {
          const existing = db
            .prepare(
              "SELECT id FROM recommendations WHERE profileId = ? AND mediaType = ? AND tmdbId = ?",
            )
            .get(req.profileId, rec.mediaType, rec.tmdbId) as
            Pick<RecommendationRow, "id"> | undefined;
          if (existing) {
            if (rec.id) idsHere.recommendation.set(rec.id, existing.id);
            continue; // Basic additive for recommendations
          }
        }
        const newRecId = crypto.randomUUID();
        if (rec.id) idsHere.recommendation.set(rec.id, newRecId);
        db.prepare(
          "INSERT OR REPLACE INTO recommendations (id, userId, profileId, title, notes, service, mediaType, tmdbId, posterUrl, tmdbData, createdAt) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
        ).run(
          newRecId,
          accountId,
          req.profileId,
          rec.title,
          rec.notes,
          rec.service,
          rec.mediaType,
          rec.tmdbId,
          rec.posterUrl,
          typeof rec.tmdbData === "string" ? rec.tmdbData : null,
          rec.createdAt,
        );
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
          const existing = db
            .prepare(
              "SELECT id FROM contacts WHERE profileId = ? AND match_key(name) = match_key(?)",
            )
            .get(req.profileId, contact.name.toLowerCase()) as Pick<ContactRow, "id"> | undefined;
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
        const friendId =
          "friendProfileId" in contact
            ? (contact.friendProfileId ?? null)
            : (contact.profileId ?? null);
        const newContactId = crypto.randomUUID();
        if (contact.id) idsHere.contact.set(contact.id, newContactId);
        db.prepare(
          "INSERT OR REPLACE INTO contacts (id, userId, profileId, name, friendProfileId, updatedAt) VALUES (?, ?, ?, ?, ?, ?)",
        ).run(
          newContactId,
          accountId,
          req.profileId,
          contact.name,
          friendId,
          contact.updatedAt ?? Date.now(),
        );
      }

      restoreRecommenders(recommenders, idsHere, () => ({
        accountId,
        profileId: req.profileId!,
      }));
      restoreEpisodeMarks(episodeMarks, idsHere, () => ({
        accountId,
        profileId: req.profileId!,
      }));

      if (profile && profile.id === req.profileId) {
        const picture = backupPicture(profile);
        db.prepare(
          "UPDATE profiles SET name = ?, initials = ?, color = COALESCE(?, color) WHERE id = ?",
        ).run(profile.name, picture.initials, picture.color, req.profileId);
      }
      if (strategy === "replace" && !showsOnly) {
        restoreSearchForMatches(accountId, req.profileId!, backup);
      }
    })();

    if (strategy === "replace") compactDatabase();
    res.json({ success: true, count: shows.length });
  } catch (e: any) {
    console.error("[ERROR] Import Data:", e);
    res.status(500).json({ error: e.message });
  }
});

router.delete("/api/data", authMiddleware, (req: AuthedRequest, res) => {
  try {
    const accountId = req.accountId!;
    const sourceScopeId = getSourceScopeId(accountId, req.profileId);
    const shows = db
      .prepare("SELECT posterUrl FROM shows WHERE profileId = ?")
      .all(req.profileId) as Pick<ShowRow, "posterUrl">[];
    const recs = db
      .prepare("SELECT posterUrl FROM recommendations WHERE profileId = ?")
      .all(req.profileId) as Pick<RecommendationRow, "posterUrl">[];
    const imagesToClean = [
      ...shows.map((s) => s.posterUrl),
      ...recs.map((r) => r.posterUrl),
    ].filter(Boolean);

    db.transaction(() => {
      db.prepare("DELETE FROM shows WHERE profileId = ?").run(req.profileId);
      // Wipe sources from the active scope. In household mode this
      // clears the shared list for everyone — matches what "Delete
      // All My Data" promises in the UI.
      db.prepare("DELETE FROM sources WHERE userId = ? AND profileId = ?").run(
        accountId,
        sourceScopeId,
      );
      db.prepare("DELETE FROM recommendations WHERE profileId = ?").run(req.profileId);
      // Contacts are profile-scoped (v12+), so wiping this
      // profile's data includes its friends list.
      db.prepare("DELETE FROM contacts WHERE profileId = ?").run(req.profileId);
      // Devices learn of the wipe through the raised generations.
      raiseSyncGeneration(accountId, req.profileId!);
      if (sourceScopeId === HOUSEHOLD_SOURCE_SCOPE_ID) {
        raiseSyncGeneration(accountId, HOUSEHOLD_SOURCE_SCOPE_ID);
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
// the household's while it used that (its row's `useHouseholdSources`, or
// in a backup from before profiles chose, the account's `householdSources`
// setting), and `ownSources` is then its own. A backup from before
// profiles chose has no own list while it shared.
export function backupSourceLists(backup: Record<string, any>): {
  own?: unknown[];
  household?: unknown[];
} {
  const sources = Array.isArray(backup.sources) ? backup.sources : [];
  const flag = backup.profile?.useHouseholdSources;
  const shared =
    flag === undefined || flag === null
      ? backup.settings?.householdSources === true
      : backupFlag(flag) === 1;
  if (!shared) return { own: sources };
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

// Restores one list's sources into [scopeId].
// Merge rules:
//   - target wins on conflict (same lowercased name in scope),
//     including suspendedAt/isActive — the target system has
//     more current information.
//   - sources only in the backup are inserted with the
//     backup's suspendedAt/isActive preserved.
// Replace mode falls through the conflict check (the scope was
// emptied first) and just inserts everything.
//
// Inserted sources get new ids, so "Same as" / "Provided by"
// links are remapped: to the new id, or to the target's source
// when the backup's one was skipped for it.
function restoreSources(
  accountId: string,
  scopeId: string,
  sources: any[],
  strategy: string,
): void {
  const sourceIds = new Map<string, string>();
  const sourcesToInsert: Array<{ src: any; id: string }> = [];
  // A second same-named source in the backup merges into the first.
  const plannedByName = new Map<string, string>();
  for (const src of sources) {
    if (typeof src?.name !== "string") continue;
    // Replace emptied the scope, so only the backup's own earlier
    // same-named source can match; names stay unique either way.
    const existing =
      strategy === "additive"
        ? (db
            .prepare(
              "SELECT id FROM sources WHERE profileId = ? AND match_key(name) = match_key(?)",
            )
            .get(scopeId, src.name.toLowerCase()) as Pick<SourceRow, "id"> | undefined)
        : undefined;
    const existingId = existing?.id ?? plannedByName.get(src.name.toLowerCase());
    if (existingId) {
      if (src.id) sourceIds.set(src.id, existingId);
      continue; // target wins entirely
    }
    const id = crypto.randomUUID();
    if (src.id) sourceIds.set(src.id, id);
    plannedByName.set(src.name.toLowerCase(), id);
    sourcesToInsert.push({ src, id });
  }

  for (const { src, id } of sourcesToInsert) {
    db.prepare(
      "INSERT OR REPLACE INTO sources (id, userId, profileId, name, type, isActive, networkName, aliasForSourceId, providedBySourceId, suspendedAt, detailsVersion, availabilityVersion, relationshipVersion, updatedAt) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
    ).run(
      id,
      accountId,
      scopeId,
      src.name,
      src.type,
      src.isActive,
      src.networkName,
      remapSourceLink(src.aliasForSourceId, sourceIds),
      remapSourceLink(src.providedBySourceId, sourceIds),
      src.suspendedAt || null,
      src.detailsVersion || 1,
      src.availabilityVersion || 1,
      src.relationshipVersion || 1,
      src.updatedAt ?? Date.now(),
    );
  }
}

// A backup's Search for Matches: the profile row's, or in a backup from
// before profiles had it, the account's `enableAI` setting.
export function backupSearchForMatches(backup: Record<string, any>): 0 | 1 | undefined {
  const flag = backup.profile?.searchForMatches;
  if (flag !== undefined && flag !== null) return backupFlag(flag);
  const enableAI = backup.settings?.enableAI;
  return typeof enableAI === "boolean" ? backupFlag(enableAI) : undefined;
}

// Replace takes the backup's Search for Matches, logged as an edit so the
// profile's devices pull it.
function restoreSearchForMatches(
  accountId: string,
  profileId: string,
  backup: Record<string, any>,
): void {
  const value = backupSearchForMatches(backup);
  const current = db
    .prepare("SELECT searchForMatches FROM profiles WHERE id = ?")
    .get(profileId) as Pick<ProfileRow, "searchForMatches"> | undefined;
  if (value === undefined || !current || current.searchForMatches === value) return;
  const editedAt = Date.now();
  db.prepare("UPDATE profiles SET searchForMatches = ? WHERE id = ?").run(value, profileId);
  recordFieldEdits(profileId, "profile", profileId, ["searchForMatches"], editedAt);
  recordServerSyncOperation({
    accountId,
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
// Replace strategy: wipe every account-scoped row across every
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
// Account-scoped tables (account_settings, contacts) follow
// target-wins-on-conflict semantics; share cross-references
// (sent/received/pending recs) use INSERT OR IGNORE because their
// PKs already enforce uniqueness. Recommender rows follow their
// show, recommendation and friend to the row each matched.
//
// Both strategies run inside a single db.transaction() so a
// partway failure doesn't leave the database half-restored.
function importFullBackup(
  payload: any,
  strategy: "replace" | "additive",
  accountId: string,
): { profilesProcessed: number } {
  const profiles: any[] = Array.isArray(payload.profiles) ? payload.profiles : [];
  const shows: any[] = Array.isArray(payload.shows) ? payload.shows : [];
  const sources: any[] = Array.isArray(payload.sources) ? payload.sources : [];
  const recommendations: any[] = Array.isArray(payload.recommendations)
    ? payload.recommendations
    : [];
  const contacts: any[] = Array.isArray(payload.contacts) ? payload.contacts : [];
  const accountSettings: any[] = Array.isArray(payload.accountSettings)
    ? payload.accountSettings
    : [];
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
  // Registrations are kept so the sends waiting with them still name their
  // sender and recipient; a device that still has the profile registers it
  // again anyway. One whose id is now a household profile is left out.
  const insertPrivateProfile = (r: any) =>
    db
      .prepare(
        `INSERT OR IGNORE INTO private_profiles (id, accountId, name, initials, color, originDeviceName, registeredAt)
         SELECT ?, ?, ?, ?, ?, ?, ? WHERE NOT EXISTS (SELECT 1 FROM profiles WHERE id = ?)`,
      )
      .run(
        r.id,
        r.accountId || "local",
        r.name,
        r.initials ?? null,
        r.color ?? null,
        r.originDeviceName ?? null,
        r.registeredAt ?? Date.now(),
        r.id,
      );

  // A backup from before profiles chose their source list and Search for
  // Matches has them as account settings, read as the migration to
  // profile settings reads them (database-migrations.ts, version 48).
  const legacySetting = (key: string) =>
    accountSettings.find((a) => a.key === key)?.value as string | undefined;
  const legacyShared = legacySetting("householdSources") === "true";
  const legacySearch = legacySetting("enableAI") === "false" ? 0 : 1;
  const exportedAt = typeof payload.exportedAt === "number" ? payload.exportedAt : Date.now();
  const restoredSettings = accountSettings.filter(
    (a) => a.key !== "householdSources" && a.key !== "enableAI",
  );
  const insertProfile = (p: any) => {
    const shared =
      p.useHouseholdSources == null ? legacyShared : backupFlag(p.useHouseholdSources) === 1;
    db.prepare(
      `
      INSERT INTO profiles (id, accountId, name, initials, color, originKind, originDeviceId, originDeviceName, createdAt, useHouseholdSources, householdJoinedAt, searchForMatches)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    `,
    ).run(
      p.id,
      p.accountId || "local",
      p.name,
      backupPicture(p).initials,
      backupPicture(p).color,
      p.originKind === "device" ? "device" : "server",
      p.originDeviceId || null,
      p.originDeviceName || null,
      p.createdAt ?? Date.now(),
      shared ? 1 : 0,
      shared ? (typeof p.householdJoinedAt === "number" ? p.householdJoinedAt : exportedAt) : null,
      p.searchForMatches == null ? legacySearch : backupFlag(p.searchForMatches),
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
        raiseSyncGeneration(accountId, profileId);
      }
      raiseSyncGeneration(accountId, HOUSEHOLD_SOURCE_SCOPE_ID);
      for (const profileId of currentProfileIds) {
        if (!restoredProfileIds.has(profileId)) deleteProfileRows(profileId);
      }

      // Order doesn't matter — there are no FK constraints in this
      // schema (the explicit FK on sources was removed in v2). Wipe
      // everything, then bulk-insert.
      for (const table of [
        "profiles",
        "shows",
        "sources",
        "recommendations",
        "contacts",
        "account_settings",
        "recommenders",
        "episode_marks",
        "received_recommendations",
        "sent_recommendations",
        "pending_recommendations",
        "private_profiles",
      ]) {
        db.prepare(`DELETE FROM ${table}`).run();
      }

      for (const p of profiles) insertProfile(p);
      for (const s of shows) insertShowRaw(s);
      for (const s of sources) insertSourceRaw(s);
      for (const r of recommendations) insertRecommendationRaw(r);
      for (const c of contacts) insertContactRaw(c);
      for (const a of restoredSettings) {
        db.prepare(
          "INSERT OR REPLACE INTO account_settings (accountId, key, value, updatedAt) VALUES (?, ?, ?, ?)",
        ).run(a.accountId, a.key, a.value, a.updatedAt ?? Date.now());
      }
      // Every row keeps its id, so the backup's rows name them as they are.
      const sameIds = {
        show: { get: (id: string) => id },
        recommendation: { get: (id: string) => id },
        contact: { get: (id: string) => id },
      } as unknown as RestoredIds;
      restoreRecommenders(recommenders, sameIds, (r) => ({
        accountId: typeof r.userId === "string" && r.userId ? r.userId : "local",
        profileId: r.profileId,
      }));
      restoreEpisodeMarks(episodeMarks, sameIds, (r) => ({
        accountId: typeof r.userId === "string" && r.userId ? r.userId : "local",
        profileId: r.profileId,
      }));
      for (const r of receivedRecommendations) {
        db.prepare(
          "INSERT OR IGNORE INTO received_recommendations (id, userId, profileId, mediaType, tmdbId, contactId, receivedAt, friendProfileId, title) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)",
        ).run(
          r.id,
          r.userId,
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
      // The household list exists only while a profile uses it.
      dropHouseholdSourcesIfUnused(accountId);
      return;
    }

    // Additive: merge per profile, then merge account-scoped tables.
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

    for (const show of shows) {
      const existing = db
        .prepare(
          "SELECT id, updatedAt FROM shows WHERE profileId = ? AND mediaType = ? AND tmdbId = ?",
        )
        .get(show.profileId, show.mediaType, show.tmdbId) as
        Pick<ShowRow, "id" | "updatedAt"> | undefined;
      idsHere.show.set(show.id, existing?.id ?? show.id);
      if (existing) {
        const existingTime = existing.updatedAt ?? 0;
        const newTime = show.updatedAt ?? Date.now();
        if (newTime > existingTime) {
          mergeBackupShow(existing.id, show.profileId, show, newTime);
        }
        continue;
      }
      insertShowRaw(show);
    }

    // Sources keep their ids here, but one skipped for a same-named
    // source already on the target has that source's id instead, and
    // links to it must follow.
    const sourceIds = new Map<string, string>();
    const sourcesToInsert: any[] = [];
    const plannedByName = new Map<string, string>();
    for (const src of sources) {
      const nameKey = `${src.profileId}\u0000${String(src.name || "").toLowerCase()}`;
      const existing = db
        .prepare("SELECT id FROM sources WHERE profileId = ? AND match_key(name) = match_key(?)")
        .get(src.profileId, String(src.name || "").toLowerCase()) as
        Pick<SourceRow, "id"> | undefined;
      const existingId = existing?.id ?? plannedByName.get(nameKey);
      if (existingId) {
        if (src.id) sourceIds.set(src.id, existingId);
        continue; // target wins on source conflict (mirrors per-profile additive)
      }
      if (src.id) sourceIds.set(src.id, src.id);
      plannedByName.set(nameKey, src.id);
      sourcesToInsert.push(src);
    }
    for (const src of sourcesToInsert) {
      insertSourceRaw({
        ...src,
        aliasForSourceId: remapSourceLink(src.aliasForSourceId, sourceIds),
        providedBySourceId: remapSourceLink(src.providedBySourceId, sourceIds),
      });
    }

    for (const rec of recommendations) {
      const existing = db
        .prepare(
          "SELECT id FROM recommendations WHERE profileId = ? AND mediaType = ? AND tmdbId = ?",
        )
        .get(rec.profileId, rec.mediaType, rec.tmdbId) as Pick<RecommendationRow, "id"> | undefined;
      idsHere.recommendation.set(rec.id, existing?.id ?? rec.id);
      if (existing) continue;
      insertRecommendationRaw(rec);
    }

    for (const c of contacts) {
      // Contacts are profile-scoped (v12+). For full-merge we
      // dedup per (profileId, lowercased name): the same friend
      // can legitimately exist on multiple profiles, but the same
      // friend twice on one profile is the conflict to skip.
      const existing = db
        .prepare("SELECT id FROM contacts WHERE profileId = ? AND match_key(name) = match_key(?)")
        .get(c.profileId, String(c.name || "").toLowerCase()) as Pick<ContactRow, "id"> | undefined;
      idsHere.contact.set(c.id, existing?.id ?? c.id);
      if (existing) continue;
      insertContactRaw(c);
    }

    for (const a of restoredSettings) {
      // PK is (accountId, key); INSERT OR IGNORE = target wins on
      // existing keys. Mirrors the per-profile import rule that
      // settings come from the target on merge.
      db.prepare(
        "INSERT OR IGNORE INTO account_settings (accountId, key, value, updatedAt) VALUES (?, ?, ?, ?)",
      ).run(a.accountId, a.key, a.value, a.updatedAt ?? Date.now());
    }

    restoreRecommenders(recommenders, idsHere, (r) => ({
      accountId: typeof r.userId === "string" && r.userId ? r.userId : "local",
      profileId: r.profileId,
    }));
    restoreEpisodeMarks(episodeMarks, idsHere, (r) => ({
      accountId: typeof r.userId === "string" && r.userId ? r.userId : "local",
      profileId: r.profileId,
    }));
    for (const r of receivedRecommendations) {
      db.prepare(
        "INSERT OR IGNORE INTO received_recommendations (id, userId, profileId, mediaType, tmdbId, contactId, receivedAt, friendProfileId, title) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)",
      ).run(
        r.id,
        r.userId,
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
    dropHouseholdSourcesIfUnused(accountId);
  })();

  return { profilesProcessed: profiles.length };
}

// A Merge's update of a show from the backup's newer copy. A position it
// moves raises progressVersion, as every other position write does, so a
// progress edit queued offline before the restore is judged against it
// rather than winding the restored position back (ADR-006).
function mergeBackupShow(id: string, profileId: string, show: any, editedAt: number): void {
  db.prepare(
    `
    UPDATE shows
       SET progressVersion = CASE
             WHEN currentSeason IS ? AND currentEpisode IS ? THEN progressVersion
             ELSE progressVersion + 1
           END,
           currentSeason = ?, currentEpisode = ?, status = COALESCE(?, status), posterUrl = ?, rating = ?, suggestToOthers = ?, comments = ?, lastWatchedAt = ?, updatedAt = ?,
           totalSeasons = ?, totalEpisodes = ?, tmdbData = ?, isArchived = ?, lastAcknowledgedEpisode = ?, watchingSpecials = ?
     WHERE id = ?
  `,
  ).run(
    show.currentSeason,
    show.currentEpisode,
    show.currentSeason,
    show.currentEpisode,
    show.status,
    show.posterUrl,
    show.rating,
    backupFlag(show.suggestToOthers),
    show.comments,
    show.lastWatchedAt,
    show.updatedAt ?? Date.now(),
    show.totalSeasons,
    show.totalEpisodes,
    show.tmdbData,
    show.isArchived,
    show.lastAcknowledgedEpisode,
    backupFlag(show.watchingSpecials),
    id,
  );
  recordFieldEdits(profileId, "show", id, MERGED_SHOW_FIELDS, editedAt);
}

// --- Verbatim insert helpers used by the full importer ---
// These differ from the per-profile importer above in that they
// preserve the backup's id columns (so FK references between rows
// in the backup remain valid post-restore). The per-profile path
// mints fresh UUIDs because it always inserts into the active
// profile, where there's no graph to preserve.

function insertShowRaw(s: any): void {
  db.prepare(
    `
    INSERT OR REPLACE INTO shows
    (id, userId, profileId, title, service, mediaType, tmdbId, currentSeason, currentEpisode, status, posterUrl, nextEpisodeReleaseDate, lastAiredDate, totalSeasons, totalEpisodes, tmdbData, isArchived, lastAcknowledgedEpisode, rating, suggestToOthers, comments, lastWatchedAt, createdAt, updatedAt, availableSince, watchingSpecials)
    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
  `,
  ).run(
    s.id,
    s.userId || "local",
    s.profileId,
    s.title,
    s.service,
    s.mediaType,
    s.tmdbId,
    s.currentSeason,
    s.currentEpisode,
    s.status ?? "watching",
    s.posterUrl,
    s.nextEpisodeReleaseDate,
    s.lastAiredDate,
    s.totalSeasons,
    s.totalEpisodes,
    s.tmdbData,
    s.isArchived,
    s.lastAcknowledgedEpisode,
    s.rating,
    backupFlag(s.suggestToOthers),
    s.comments,
    s.lastWatchedAt,
    s.createdAt ?? Date.now(),
    s.updatedAt ?? Date.now(),
    s.availableSince ?? null,
    backupFlag(s.watchingSpecials),
  );
}

// Where a "Same as" / "Provided by" link points after an import, given
// each backup source id's id on this server. A link to a source the
// backup does not hold is dropped rather than left pointing at nothing.
function remapSourceLink(link: unknown, sourceIds: Map<string, string>): string | null {
  return typeof link === "string" && link ? (sourceIds.get(link) ?? null) : null;
}

function insertSourceRaw(s: any): void {
  db.prepare(
    `
    INSERT OR REPLACE INTO sources
    (id, userId, profileId, name, type, isActive, networkName, aliasForSourceId, providedBySourceId, suspendedAt, detailsVersion, availabilityVersion, relationshipVersion, updatedAt)
    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
  `,
  ).run(
    s.id,
    s.userId || "local",
    s.profileId,
    s.name,
    s.type,
    s.isActive,
    s.networkName || null,
    s.aliasForSourceId || null,
    s.providedBySourceId || null,
    s.suspendedAt || null,
    s.detailsVersion || 1,
    s.availabilityVersion || 1,
    s.relationshipVersion || 1,
    s.updatedAt ?? Date.now(),
  );
}

function insertRecommendationRaw(r: any): void {
  db.prepare(
    `
    INSERT OR REPLACE INTO recommendations
    (id, userId, profileId, title, notes, service, mediaType, tmdbId, posterUrl, createdAt)
    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
  `,
  ).run(
    r.id,
    r.userId || "local",
    r.profileId,
    r.title,
    r.notes,
    r.service,
    r.mediaType,
    r.tmdbId,
    r.posterUrl,
    r.createdAt ?? Date.now(),
  );
}

function insertContactRaw(c: any): void {
  // The full importer preserves owning `profileId` from the
  // backup verbatim (the row already targets the right profile).
  // Friend-id resolution disambiguates the v12+ format from the
  // legacy pre-v6 format where `profileId` meant the friend.
  const isLegacyFormat = !("friendProfileId" in c);
  const friendId = isLegacyFormat ? (c.profileId ?? null) : (c.friendProfileId ?? null);
  const owningProfileId = isLegacyFormat ? null : (c.profileId ?? null);
  db.prepare(
    `
    INSERT OR REPLACE INTO contacts
    (id, userId, profileId, name, friendProfileId, updatedAt)
    VALUES (?, ?, ?, ?, ?, ?)
  `,
  ).run(c.id, c.userId || "local", owningProfileId, c.name, friendId, c.updatedAt ?? Date.now());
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

// A profile's marks as its table holds them.
function profileEpisodeMarks(accountId: string, profileId: string | undefined) {
  return listEpisodeMarks(profileId).map((mark) => ({ ...mark, userId: accountId }));
}

// A backup's episode marks, pointed at their show's id after the import. One
// whose show the import left out is dropped, and the newest edit of each mark
// wins, whichever copy of the show did.
function restoreEpisodeMarks(
  rows: unknown,
  idsHere: RestoredIds,
  owner: (row: any) => { accountId: string; profileId: unknown },
): void {
  for (const row of Array.isArray(rows) ? rows : []) {
    const mark = readEpisodeMark(row);
    if (!mark) continue;
    const showId = idsHere.show.get(mark.showId);
    const { accountId, profileId } = owner(row);
    if (!showId || typeof profileId !== "string" || !hasMarkedShow(profileId, showId)) continue;
    storeEpisodeMark(accountId, profileId, { ...mark, showId });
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
  owner: (row: any) => { accountId: string; profileId: unknown },
): void {
  for (const row of Array.isArray(rows) ? rows : []) {
    if (!row || typeof row !== "object") continue;
    const r = row as Record<string, any>;
    if (!isRecommenderParentKind(r.parentKind) || typeof r.parentId !== "string") continue;
    if (typeof r.name !== "string") continue;
    const parentId = idsHere[r.parentKind].get(r.parentId);
    const { accountId, profileId } = owner(r);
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
      accountId,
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

// A sent row from a backup. Backups written before schema 29 carry rows
// in the old shape (show and contact ids), which nothing can read, so
// those are dropped.
function insertSentRaw(r: any): void {
  if (!r?.id || !r.profileId || !r.friendProfileId || !r.title) return;
  db.prepare(
    "INSERT OR IGNORE INTO sent_recommendations (id, userId, profileId, friendProfileId, mediaType, tmdbId, title, sentAt) VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
  ).run(
    r.id,
    r.userId || "local",
    r.profileId,
    r.friendProfileId,
    r.mediaType,
    r.tmdbId ?? null,
    r.title,
    r.sentAt ?? Date.now(),
  );
}
