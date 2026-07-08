/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Backup / restore / wipe endpoints. Three import strategies:
//
//   - 'replace'         — drop the active profile's rows and insert
//                         the backup's; profile-scoped, so contacts
//                         (account-scoped) are left alone.
//   - 'additive'        — merge by tmdbId / lowercase-name match;
//                         compares updatedAt timestamps and skips
//                         older rows.
//   - 'recommendations' — a backup payload of shows is treated as
//                         a list of recommendations from a named
//                         recommender (the import payload's
//                         `recommenderName`). Used to import a
//                         friend's library as suggestions rather
//                         than as your own watch state.
//
// Source-list scoping rules:
//   - Export: sources are queried under the *source scope* in effect
//     for the active account. In household mode that's a single
//     shared list keyed by the `__household__` sentinel; otherwise
//     it's the active profile id. The payload also carries a
//     `settings` object (householdSources, enableAI,
//     showRecommendations) so a wipe-and-restore reproduces the
//     toggles too.
//   - Replace import: settings come from the backup, then sources
//     are written under whichever scope the backup specified
//     (the resulting toggle value drives the new scope id).
//   - Additive (merge) import: settings are NOT restored — the
//     target wins for the household flag. Sources are merged into
//     the *target's* current scope. For each source in the backup,
//     if a same-named row already exists in the target the target
//     wins entirely (including suspendedAt). Sources only present
//     in the backup are inserted with their suspendedAt preserved.
//
// `/api/export/recommendations` re-uses the share-bundle envelope
// (encrypted with the user's shared secret) — same wire format as
// `/api/share/bundle`, but the shows are *the user's whole library*
// rather than a hand-picked selection.

import { Router } from "express";
import crypto from "crypto";
import { db } from "../db";
import { LATEST_SCHEMA_VERSION } from "../../database-migrations";
import { authMiddleware, type AuthedRequest } from "../auth";
import { cleanupCachedImage } from "../imageCache";
import { encryptBundle, type ShareBundleData } from "../services/share";
import {
  getAccountSetting,
  getSourceScopeId,
  setAccountSetting,
  type AccountSettingKey,
} from "../sourceScope";
import { getInstanceId, setInstanceId } from "../instance";
import type { ContactRow, ProfileRow, RecommendationRow, ShowRow, SourceRow } from "../db/types";

const router = Router();

interface BackupSettings {
  householdSources?: boolean;
  enableAI?: boolean;
  showRecommendations?: boolean;
}

function readAccountSettings(accountId: string): Required<BackupSettings> {
  return {
    householdSources: getAccountSetting<boolean>(accountId, "householdSources", false),
    enableAI: getAccountSetting<boolean>(accountId, "enableAI", true),
    showRecommendations: getAccountSetting<boolean>(accountId, "showRecommendations", true),
  };
}

// SHA-256 of the JSON-serialized backup payload. Backups aren't
// encrypted, so this is an integrity check rather than a security
// boundary — a tampered file is detectable, not prevented. The
// round trip is stable because:
//   - Producer constructs `payloadWithoutHash`, hashes it, then
//     emits `{ ...payloadWithoutHash, integrityHash }`. The hash
//     field is always last on the wire.
//   - Consumer destructures `{ integrityHash, ...rest } = body`.
//     V8 preserves insertion order for string keys, so `rest`
//     re-serializes to the exact bytes the producer hashed.
// If a future change reorders fields in the export response, the
// hash check on older backups stays valid because the consumer
// hashes whatever order it received.
function computeIntegrityHash(payloadWithoutHash: object): string {
  return crypto.createHash("sha256").update(JSON.stringify(payloadWithoutHash)).digest("hex");
}

interface IntegrityCheckResult {
  ok: boolean;
  reason?: string;
}

// Verify a backup body's `integrityHash` against a fresh hash of
// its other fields. Backups predating this field (no `integrityHash`
// key) skip verification and return ok — we don't want to lock
// existing users out of their own data. Mismatch is a hard failure
// because the alternative is silently importing a corrupted file.
function verifyBackupIntegrity(
  body: { integrityHash?: unknown } & Record<string, unknown>,
): IntegrityCheckResult {
  if (typeof body !== "object" || body == null) {
    return { ok: false, reason: "Backup payload is not an object." };
  }
  const claimed = body.integrityHash;
  if (claimed === undefined || claimed === null) return { ok: true };
  if (typeof claimed !== "string") {
    return { ok: false, reason: "integrityHash is present but not a string." };
  }
  const { integrityHash: _omit, ...rest } = body;
  void _omit;
  const computed = computeIntegrityHash(rest);
  if (computed !== claimed) {
    return {
      ok: false,
      reason: "Backup integrity check failed — the file may be corrupt or modified.",
    };
  }
  return { ok: true };
}

router.get("/api/export", authMiddleware, (req: AuthedRequest, res) => {
  try {
    const type = req.query.type; // 'shows' | 'all' | 'full'
    const accountId = req.accountId!;
    const noAuth = process.env.AUTHORIZATION_REQUIRED !== "true";
    const instanceId = getInstanceId();

    if (type === "full") {
      // "Full" is a server-wide snapshot: every profile, every
      // account-scoped row, every share cross-reference. Restoring
      // it overwrites everything, so we restrict it to the no-auth
      // model where one user owns the whole instance. Multi-tenant
      // (Firebase) deployments would let one user dump or trample
      // every other user's data, which is exactly the trust
      // boundary AUTHORIZATION_REQUIRED exists to enforce.
      if (!noAuth) {
        return res.status(403).json({
          error: "Full server backup is only available when AUTHORIZATION_REQUIRED is not set.",
        });
      }
      const snapshot = db.transaction(() => ({
        profiles: db.prepare("SELECT * FROM profiles").all(),
        shows: db.prepare("SELECT * FROM shows").all(),
        sources: db.prepare("SELECT * FROM sources").all(),
        recommendations: db.prepare("SELECT * FROM recommendations").all(),
        contacts: db.prepare("SELECT * FROM contacts").all(),
        networkPrefs: db.prepare("SELECT * FROM network_preferences").all(),
        accountSettings: db.prepare("SELECT * FROM account_settings").all(),
        showRecommenders: db.prepare("SELECT * FROM show_recommenders").all(),
        recommendationRecommenders: db.prepare("SELECT * FROM recommendation_recommenders").all(),
        receivedRecommendations: db.prepare("SELECT * FROM received_recommendations").all(),
        sentRecommendations: db.prepare("SELECT * FROM sent_recommendations").all(),
        pendingRecommendations: db.prepare("SELECT * FROM pending_recommendations").all(),
      }))();

      const payload = {
        type: "mytv-backup-full",
        schemaVersion: LATEST_SCHEMA_VERSION,
        exportedAt: new Date().toISOString(),
        instanceId,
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
        schemaVersion: LATEST_SCHEMA_VERSION,
        exportedAt: new Date().toISOString(),
        instanceId,
        userId: payloadId,
        accountId,
        profileId: req.profileId,
        shows,
        sources: [],
        recommendations: [],
        contacts: [],
        networkPrefs: [],
        profile: null,
        settings: readAccountSettings(accountId),
      };
      res.json({ ...payload, integrityHash: computeIntegrityHash(payload) });
      return;
    }

    const sourceScopeId = getSourceScopeId(accountId, req.profileId);
    const sources = db.prepare("SELECT * FROM sources WHERE profileId = ?").all(sourceScopeId);
    const recommendations = db
      .prepare("SELECT * FROM recommendations WHERE profileId = ?")
      .all(req.profileId);
    const contacts = db.prepare("SELECT * FROM contacts WHERE profileId = ?").all(req.profileId);
    const networkPrefs = db
      .prepare("SELECT * FROM network_preferences WHERE profileId = ?")
      .all(req.profileId);

    let profile = null;
    if (noAuth || accountId === "local") {
      profile = db.prepare("SELECT * FROM profiles WHERE id = ?").get(req.profileId) || null;
    }

    const payloadId = accountId === "local" ? req.profileId : accountId;

    const payload = {
      type: "mytv-backup-all",
      schemaVersion: LATEST_SCHEMA_VERSION,
      exportedAt: new Date().toISOString(),
      instanceId,
      userId: payloadId,
      accountId,
      profileId: req.profileId,
      shows,
      sources,
      recommendations,
      contacts,
      networkPrefs,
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
    const { mySecret } = req.body;
    if (!mySecret) return res.status(400).json({ error: "No shared secret available." });

    const shows = db
      .prepare("SELECT title, service, tmdbId, posterUrl, tmdbData FROM shows WHERE profileId = ?")
      .all(req.profileId) as Pick<
      ShowRow,
      "title" | "service" | "tmdbId" | "posterUrl" | "tmdbData"
    >[];
    const user = db.prepare("SELECT id, name FROM profiles WHERE id = ?").get(req.profileId) as
      | Pick<ProfileRow, "id" | "name">
      | undefined;
    const senderName = req.body.senderName || (user ? user.name : "A Friend");

    const bundle: ShareBundleData = {
      senderName,
      shows: shows.map((s) => ({
        title: s.title,
        service: s.service,
        tmdbId: s.tmdbId,
        posterUrl: s.posterUrl,
      })),
      timestamp: Date.now(),
    };

    // Note: this returns the raw envelope object (not the ASCII-
    // armored payload) for historical reasons — the client wraps
    // it differently than the `/api/share/bundle` payload. Going
    // through the same encryption helper so the format stays in
    // lockstep with share/bundle.
    const armored = encryptBundle(bundle, mySecret, req.profileId!);
    // Re-extract the inner JSON envelope for the legacy response shape.
    const envelope = JSON.parse(Buffer.from(armored.split("\n")[1], "base64").toString("utf-8"));
    res.json(envelope);
  } catch (e: any) {
    res.status(500).json({ error: e.message });
  }
});

router.post("/api/import", authMiddleware, (req: AuthedRequest, res) => {
  // Integrity check before any side effects. Older backups without
  // an integrityHash skip the check and proceed (we don't want to
  // lock anyone out of their pre-feature backups). Anything with a
  // mismatched hash is refused with a 400 — silent partial imports
  // of corrupted data are the worst-case outcome we're protecting
  // against here.
  const integrity = verifyBackupIntegrity(req.body ?? {});
  if (!integrity.ok) {
    return res.status(400).json({ error: integrity.reason });
  }

  const {
    type,
    shows = [],
    sources = [],
    recommendations = [],
    contacts = [],
    networkPrefs = [],
    profile,
    settings,
    strategy = "additive",
    recommenderName = "Backup Import",
    instanceId: incomingInstanceId,
  } = req.body;
  const incomingSettings: BackupSettings | undefined =
    settings && typeof settings === "object" ? settings : undefined;
  const noAuth = process.env.AUTHORIZATION_REQUIRED !== "true";
  const accountId = req.accountId!;

  // Full server backup is its own beast — every table, every
  // profile. Same gate as the export side: only available in the
  // no-auth single-tenant model where one user owns the whole
  // instance. Branches early so the per-profile pipeline below
  // doesn't have to special-case the multi-profile shape.
  if (type === "mytv-backup-full") {
    if (!noAuth) {
      return res.status(403).json({
        error: "Full server backup is only available when AUTHORIZATION_REQUIRED is not set.",
      });
    }
    try {
      const result = importFullBackup(req.body, strategy);
      // GUID rule: if the user proceeded past the mismatch warning
      // (or there was no mismatch), inherit the backup's instanceId
      // so subsequent backups stay tagged with the source-of-truth
      // identity. See server/instance.ts for the policy rationale.
      if (incomingInstanceId && typeof incomingInstanceId === "string") {
        setInstanceId(incomingInstanceId);
      }
      return res.json({ success: true, ...result });
    } catch (e: any) {
      console.error("[ERROR] Import Full Backup:", e);
      return res.status(500).json({ error: e.message });
    }
  }

  try {
    db.transaction(() => {
      // Replace mode reproduces the backup verbatim, including
      // the household-sources flag. Settings have to be applied
      // *before* we compute the source scope id so the new sources
      // land under the right key.
      if (strategy === "replace" && incomingSettings) {
        for (const key of [
          "householdSources",
          "enableAI",
          "showRecommendations",
        ] as AccountSettingKey[]) {
          if (typeof incomingSettings[key] === "boolean") {
            setAccountSetting(accountId, key, incomingSettings[key]);
          }
        }
      }

      const sourceScopeId = getSourceScopeId(accountId, req.profileId);

      if (strategy === "replace") {
        db.prepare("DELETE FROM shows WHERE profileId = ?").run(req.profileId);
        // Replace = "the backup is source of truth." Clear every
        // source row in the account, not just the active scope, so
        // we never leave orphaned rows behind in the slot the
        // (potentially flipped) householdSources setting just left.
        db.prepare("DELETE FROM sources WHERE userId = ?").run(accountId);
        db.prepare("DELETE FROM recommendations WHERE profileId = ?").run(req.profileId);
        db.prepare("DELETE FROM network_preferences WHERE profileId = ?").run(req.profileId);
      }

      if (strategy === "recommendations") {
        const insertRec = db.prepare(`
          INSERT INTO recommendations (id, userId, profileId, title, recommender, notes, service, tmdbId, posterUrl, createdAt)
          VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        `);

        for (const show of shows) {
          if (!show.tmdbId) continue;
          const existingShow = db
            .prepare("SELECT id FROM shows WHERE profileId = ? AND tmdbId = ?")
            .get(req.profileId, show.tmdbId) as Pick<ShowRow, "id"> | undefined;
          if (existingShow) continue;

          const existingRec = db
            .prepare(
              "SELECT id, recommender FROM recommendations WHERE profileId = ? AND tmdbId = ?",
            )
            .get(req.profileId, show.tmdbId) as
            | Pick<RecommendationRow, "id" | "recommender">
            | undefined;
          if (existingRec) {
            if (existingRec.recommender && !existingRec.recommender.includes(recommenderName)) {
              const newRecommender = existingRec.recommender
                ? existingRec.recommender + ", " + recommenderName
                : recommenderName;
              db.prepare("UPDATE recommendations SET recommender = ? WHERE id = ?").run(
                newRecommender,
                existingRec.id,
              );
            }
            continue;
          }

          insertRec.run(
            crypto.randomUUID(),
            accountId,
            req.profileId,
            show.title,
            recommenderName,
            show.comments || "",
            show.service,
            show.tmdbId,
            show.posterUrl,
            new Date().toISOString(),
          );
        }
        return; // Stop here, don't import the rest
      }

      // Migrate shows (additive or replace)
      for (const show of shows) {
        if (strategy === "additive") {
          // Check if show exists by tmdbId
          const existing = db
            .prepare("SELECT id, updatedAt FROM shows WHERE profileId = ? AND tmdbId = ?")
            .get(req.profileId, show.tmdbId) as Pick<ShowRow, "id" | "updatedAt"> | undefined;
          if (existing) {
            // Ensure we use timestamps for comparison. If backup is older, skip.
            const existingTime = existing.updatedAt ? new Date(existing.updatedAt).getTime() : 0;
            const newTime = show.updatedAt ? new Date(show.updatedAt).getTime() : Date.now();

            if (newTime > existingTime) {
              const updateStmt = db.prepare(`
                UPDATE shows
                SET currentSeason = ?, currentEpisode = ?, status = ?, posterUrl = ?, rating = ?, comments = ?, lastWatchedAt = ?, updatedAt = ?,
                    totalSeasons = ?, totalEpisodes = ?, tmdbData = ?, isArchived = ?, lastAcknowledgedEpisode = ?
                WHERE id = ?
              `);
              updateStmt.run(
                show.currentSeason,
                show.currentEpisode,
                show.status,
                show.posterUrl,
                show.rating,
                show.comments,
                show.lastWatchedAt,
                show.updatedAt || new Date().toISOString(),
                show.totalSeasons,
                show.totalEpisodes,
                show.tmdbData,
                show.isArchived,
                show.lastAcknowledgedEpisode,
                existing.id,
              );
            }
            continue;
          }
        }

        // If replace, or additive and it's missing:
        const insertStmt = db.prepare(`
          INSERT OR REPLACE INTO shows
          (id, userId, profileId, title, service, tmdbId, currentSeason, currentEpisode, status, posterUrl, nextEpisodeReleaseDate, lastAiredDate, totalSeasons, totalEpisodes, tmdbData, isArchived, lastAcknowledgedEpisode, rating, comments, lastWatchedAt, createdAt, updatedAt)
          VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        `);
        insertStmt.run(
          crypto.randomUUID(),
          accountId,
          req.profileId,
          show.title,
          show.service,
          show.tmdbId,
          show.currentSeason,
          show.currentEpisode,
          show.status,
          show.posterUrl,
          show.nextEpisodeReleaseDate,
          show.lastAiredDate,
          show.totalSeasons,
          show.totalEpisodes,
          show.tmdbData,
          show.isArchived,
          show.lastAcknowledgedEpisode,
          show.rating,
          show.comments,
          show.lastWatchedAt,
          show.createdAt,
          show.updatedAt || new Date().toISOString(),
        );
      }

      // Migrate sources
      // Merge rules:
      //   - target wins on conflict (same lowercased name in scope),
      //     including suspendedAt/isActive — the target system has
      //     more current information.
      //   - sources only in the backup are inserted with the
      //     backup's suspendedAt/isActive preserved.
      // Replace mode falls through the conflict check (the scope was
      // emptied above) and just inserts everything.
      for (const src of sources) {
        if (strategy === "additive") {
          const existing = db
            .prepare("SELECT id FROM sources WHERE profileId = ? AND LOWER(name) = ?")
            .get(sourceScopeId, src.name.toLowerCase()) as Pick<SourceRow, "id"> | undefined;
          if (existing) continue; // target wins entirely
        }

        db.prepare(
          "INSERT OR REPLACE INTO sources (id, userId, profileId, name, type, isActive, networkName, aliasForSourceId, providedBySourceId, suspendedAt, detailsVersion, availabilityVersion, relationshipVersion, updatedAt) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
        ).run(
          crypto.randomUUID(),
          accountId,
          sourceScopeId,
          src.name,
          src.type,
          src.isActive,
          src.networkName,
          src.aliasForSourceId || null,
          src.providedBySourceId || null,
          src.suspendedAt || null,
          src.detailsVersion || 1,
          src.availabilityVersion || 1,
          src.relationshipVersion || 1,
          src.updatedAt || new Date().toISOString(),
        );
      }

      // Migrate recommendations
      for (const rec of recommendations) {
        if (strategy === "additive") {
          const existing = db
            .prepare("SELECT id FROM recommendations WHERE profileId = ? AND tmdbId = ?")
            .get(req.profileId, rec.tmdbId) as Pick<RecommendationRow, "id"> | undefined;
          if (existing) continue; // Basic additive for recommendations
        }
        db.prepare(
          "INSERT OR REPLACE INTO recommendations (id, userId, profileId, title, recommender, notes, service, tmdbId, posterUrl, createdAt) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
        ).run(
          crypto.randomUUID(),
          accountId,
          req.profileId,
          rec.title,
          rec.recommender,
          rec.notes,
          rec.service,
          rec.tmdbId,
          rec.posterUrl,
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
            .prepare("SELECT id FROM contacts WHERE profileId = ? AND LOWER(name) = ?")
            .get(req.profileId, contact.name.toLowerCase()) as Pick<ContactRow, "id"> | undefined;
          if (existing) continue;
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
        db.prepare(
          "INSERT OR REPLACE INTO contacts (id, userId, profileId, name, friendProfileId, secret, updatedAt) VALUES (?, ?, ?, ?, ?, ?, ?)",
        ).run(
          crypto.randomUUID(),
          accountId,
          req.profileId,
          contact.name,
          friendId,
          contact.secret,
          contact.updatedAt || new Date().toISOString(),
        );
      }

      // Migrate network prefs
      for (const pref of networkPrefs) {
        db.prepare(
          "INSERT OR REPLACE INTO network_preferences (userId, profileId, networkName, serviceName, updatedAt) VALUES (?, ?, ?, ?, ?)",
        ).run(
          accountId,
          req.profileId,
          pref.networkName,
          pref.serviceName,
          pref.updatedAt || new Date().toISOString(),
        );
      }

      // Update profile when running without auth (or for the local sentinel account)
      if ((noAuth || accountId === "local") && profile && profile.id === req.profileId) {
        db.prepare("UPDATE profiles SET name = ?, avatar = ? WHERE id = ?").run(
          profile.name,
          profile.avatar,
          req.profileId,
        );
      }

      // GUID rule (per-profile import): same as full — if the
      // backup carries an instanceId, inherit it. The DataManager
      // shows the mismatch warning before sending, so by the time
      // we get here the user has already accepted.
      if (incomingInstanceId && typeof incomingInstanceId === "string") {
        setInstanceId(incomingInstanceId);
      }
    })();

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
      db.prepare("DELETE FROM network_preferences WHERE profileId = ?").run(req.profileId);
      // Contacts are profile-scoped (v12+), so wiping this
      // profile's data includes its friends list.
      db.prepare("DELETE FROM contacts WHERE profileId = ?").run(req.profileId);
    })();

    imagesToClean.forEach(cleanupCachedImage);

    res.json({ success: true });
  } catch (e: any) {
    console.error("[ERROR] Delete Data:", e);
    res.status(500).json({ error: e.message });
  }
});

// --- Full server backup import ---
//
// Replace strategy: wipe every account-scoped row across every
// table, then re-insert from the backup *preserving original ids*
// (profile / source / show / etc). Preserving ids matters because
// FK references between tables (shows.profileId, sources.profileId,
// show_recommenders.showId, etc.) are by id — minting fresh ones
// would break the graph.
//
// Additive strategy: match each backup profile against the target
// by id. If found, run the per-profile additive merge for that
// profile's shows / sources / recommendations / network prefs
// (mirroring the per-profile import rules above). If not found,
// insert the profile row + every row that references it verbatim.
// Account-scoped tables (account_settings, contacts) follow
// target-wins-on-conflict semantics; share cross-references
// (show_recommenders, sent/received/pending recs) use INSERT OR
// IGNORE because their PKs already enforce uniqueness.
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
  const networkPrefs: any[] = Array.isArray(payload.networkPrefs) ? payload.networkPrefs : [];
  const accountSettings: any[] = Array.isArray(payload.accountSettings)
    ? payload.accountSettings
    : [];
  const showRecommenders: any[] = Array.isArray(payload.showRecommenders)
    ? payload.showRecommenders
    : [];
  const recommendationRecommenders: any[] = Array.isArray(payload.recommendationRecommenders)
    ? payload.recommendationRecommenders
    : [];
  const receivedRecommendations: any[] = Array.isArray(payload.receivedRecommendations)
    ? payload.receivedRecommendations
    : [];
  const sentRecommendations: any[] = Array.isArray(payload.sentRecommendations)
    ? payload.sentRecommendations
    : [];
  const pendingRecommendations: any[] = Array.isArray(payload.pendingRecommendations)
    ? payload.pendingRecommendations
    : [];

  db.transaction(() => {
    if (strategy === "replace") {
      // Order doesn't matter — there are no FK constraints in this
      // schema (the explicit FK on sources was removed in v2). Wipe
      // everything, then bulk-insert.
      for (const table of [
        "profiles",
        "shows",
        "sources",
        "recommendations",
        "contacts",
        "network_preferences",
        "account_settings",
        "show_recommenders",
        "recommendation_recommenders",
        "received_recommendations",
        "sent_recommendations",
        "pending_recommendations",
      ]) {
        db.prepare(`DELETE FROM ${table}`).run();
      }

      for (const p of profiles) {
        db.prepare(
          `
          INSERT INTO profiles (id, accountId, name, avatar, originKind, originDeviceId, originDeviceName, createdAt)
          VALUES (?, ?, ?, ?, ?, ?, ?, ?)
        `,
        ).run(
          p.id,
          p.accountId || "local",
          p.name,
          p.avatar || null,
          p.originKind === "device" ? "device" : "server",
          p.originDeviceId || null,
          p.originDeviceName || null,
          p.createdAt || new Date().toISOString(),
        );
      }
      for (const s of shows) insertShowRaw(s);
      for (const s of sources) insertSourceRaw(s);
      for (const r of recommendations) insertRecommendationRaw(r);
      for (const c of contacts) insertContactRaw(c);
      for (const n of networkPrefs) insertNetworkPrefRaw(n);
      for (const a of accountSettings) {
        db.prepare(
          "INSERT OR REPLACE INTO account_settings (accountId, key, value, updatedAt) VALUES (?, ?, ?, ?)",
        ).run(a.accountId, a.key, a.value, a.updatedAt || new Date().toISOString());
      }
      for (const r of showRecommenders) {
        db.prepare("INSERT OR IGNORE INTO show_recommenders (showId, contactId) VALUES (?, ?)").run(
          r.showId,
          r.contactId,
        );
      }
      for (const r of recommendationRecommenders) {
        db.prepare(
          "INSERT OR IGNORE INTO recommendation_recommenders (recommendationId, contactId) VALUES (?, ?)",
        ).run(r.recommendationId, r.contactId);
      }
      for (const r of receivedRecommendations) {
        db.prepare(
          "INSERT OR IGNORE INTO received_recommendations (id, userId, profileId, tmdbId, contactId, receivedAt) VALUES (?, ?, ?, ?, ?, ?)",
        ).run(
          r.id,
          r.userId,
          r.profileId,
          r.tmdbId ?? null,
          r.contactId,
          r.receivedAt || new Date().toISOString(),
        );
      }
      for (const r of sentRecommendations) {
        db.prepare(
          "INSERT OR IGNORE INTO sent_recommendations (recommendationId, contactId, sentAt) VALUES (?, ?, ?)",
        ).run(r.recommendationId, r.contactId, r.sentAt || new Date().toISOString());
      }
      for (const r of pendingRecommendations) {
        db.prepare(
          "INSERT OR IGNORE INTO pending_recommendations (id, senderProfileId, recipientProfileId, recommendationIds, sentAt, status) VALUES (?, ?, ?, ?, ?, ?)",
        ).run(
          r.id,
          r.senderProfileId,
          r.recipientProfileId,
          r.recommendationIds,
          r.sentAt || new Date().toISOString(),
          r.status || "pending",
        );
      }
      return;
    }

    // Additive: merge per profile, then merge account-scoped tables.
    const existingProfileIds = new Set(
      (db.prepare("SELECT id FROM profiles").all() as Pick<ProfileRow, "id">[]).map((p) => p.id),
    );

    for (const p of profiles) {
      if (!existingProfileIds.has(p.id)) {
        db.prepare(
          `
          INSERT INTO profiles (id, accountId, name, avatar, originKind, originDeviceId, originDeviceName, createdAt)
          VALUES (?, ?, ?, ?, ?, ?, ?, ?)
        `,
        ).run(
          p.id,
          p.accountId || "local",
          p.name,
          p.avatar || null,
          p.originKind === "device" ? "device" : "server",
          p.originDeviceId || null,
          p.originDeviceName || null,
          p.createdAt || new Date().toISOString(),
        );
      }
      // existing profile rows are not modified — target wins on
      // profile metadata (name/avatar/etc.).
    }

    for (const show of shows) {
      const existing = db
        .prepare("SELECT id, updatedAt FROM shows WHERE profileId = ? AND tmdbId = ?")
        .get(show.profileId, show.tmdbId) as Pick<ShowRow, "id" | "updatedAt"> | undefined;
      if (existing) {
        const existingTime = existing.updatedAt ? new Date(existing.updatedAt).getTime() : 0;
        const newTime = show.updatedAt ? new Date(show.updatedAt).getTime() : Date.now();
        if (newTime > existingTime) {
          db.prepare(
            `
            UPDATE shows
               SET currentSeason = ?, currentEpisode = ?, status = ?, posterUrl = ?, rating = ?, comments = ?, lastWatchedAt = ?, updatedAt = ?,
                   totalSeasons = ?, totalEpisodes = ?, tmdbData = ?, isArchived = ?, lastAcknowledgedEpisode = ?
             WHERE id = ?
          `,
          ).run(
            show.currentSeason,
            show.currentEpisode,
            show.status,
            show.posterUrl,
            show.rating,
            show.comments,
            show.lastWatchedAt,
            show.updatedAt || new Date().toISOString(),
            show.totalSeasons,
            show.totalEpisodes,
            show.tmdbData,
            show.isArchived,
            show.lastAcknowledgedEpisode,
            existing.id,
          );
        }
        continue;
      }
      insertShowRaw(show);
    }

    for (const src of sources) {
      const existing = db
        .prepare("SELECT id FROM sources WHERE profileId = ? AND LOWER(name) = ?")
        .get(src.profileId, String(src.name || "").toLowerCase()) as
        | Pick<SourceRow, "id">
        | undefined;
      if (existing) continue; // target wins on source conflict (mirrors per-profile additive)
      insertSourceRaw(src);
    }

    for (const rec of recommendations) {
      const existing = db
        .prepare("SELECT id FROM recommendations WHERE profileId = ? AND tmdbId = ?")
        .get(rec.profileId, rec.tmdbId) as Pick<RecommendationRow, "id"> | undefined;
      if (existing) continue;
      insertRecommendationRaw(rec);
    }

    for (const c of contacts) {
      // Contacts are profile-scoped (v12+). For full-merge we
      // dedup per (profileId, lowercased name): the same friend
      // can legitimately exist on multiple profiles, but the same
      // friend twice on one profile is the conflict to skip.
      const existing = db
        .prepare("SELECT id FROM contacts WHERE profileId = ? AND LOWER(name) = ?")
        .get(c.profileId, String(c.name || "").toLowerCase()) as Pick<ContactRow, "id"> | undefined;
      if (existing) continue;
      insertContactRaw(c);
    }

    for (const n of networkPrefs) {
      // PK is (userId, networkName); INSERT OR IGNORE preserves the
      // target's choice when both sides have an opinion.
      db.prepare(
        "INSERT OR IGNORE INTO network_preferences (userId, profileId, networkName, serviceName, updatedAt) VALUES (?, ?, ?, ?, ?)",
      ).run(
        n.userId || "local",
        n.profileId,
        n.networkName,
        n.serviceName,
        n.updatedAt || new Date().toISOString(),
      );
    }

    for (const a of accountSettings) {
      // PK is (accountId, key); INSERT OR IGNORE = target wins on
      // existing keys. Mirrors the per-profile import rule that
      // settings come from the target on merge.
      db.prepare(
        "INSERT OR IGNORE INTO account_settings (accountId, key, value, updatedAt) VALUES (?, ?, ?, ?)",
      ).run(a.accountId, a.key, a.value, a.updatedAt || new Date().toISOString());
    }

    for (const r of showRecommenders) {
      db.prepare("INSERT OR IGNORE INTO show_recommenders (showId, contactId) VALUES (?, ?)").run(
        r.showId,
        r.contactId,
      );
    }
    for (const r of recommendationRecommenders) {
      db.prepare(
        "INSERT OR IGNORE INTO recommendation_recommenders (recommendationId, contactId) VALUES (?, ?)",
      ).run(r.recommendationId, r.contactId);
    }
    for (const r of receivedRecommendations) {
      db.prepare(
        "INSERT OR IGNORE INTO received_recommendations (id, userId, profileId, tmdbId, contactId, receivedAt) VALUES (?, ?, ?, ?, ?, ?)",
      ).run(
        r.id,
        r.userId,
        r.profileId,
        r.tmdbId ?? null,
        r.contactId,
        r.receivedAt || new Date().toISOString(),
      );
    }
    for (const r of sentRecommendations) {
      db.prepare(
        "INSERT OR IGNORE INTO sent_recommendations (recommendationId, contactId, sentAt) VALUES (?, ?, ?)",
      ).run(r.recommendationId, r.contactId, r.sentAt || new Date().toISOString());
    }
    for (const r of pendingRecommendations) {
      db.prepare(
        "INSERT OR IGNORE INTO pending_recommendations (id, senderProfileId, recipientProfileId, recommendationIds, sentAt, status) VALUES (?, ?, ?, ?, ?, ?)",
      ).run(
        r.id,
        r.senderProfileId,
        r.recipientProfileId,
        r.recommendationIds,
        r.sentAt || new Date().toISOString(),
        r.status || "pending",
      );
    }
  })();

  return { profilesProcessed: profiles.length };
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
    (id, userId, profileId, title, service, tmdbId, currentSeason, currentEpisode, status, posterUrl, nextEpisodeReleaseDate, lastAiredDate, totalSeasons, totalEpisodes, tmdbData, isArchived, lastAcknowledgedEpisode, rating, comments, lastWatchedAt, createdAt, updatedAt)
    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
  `,
  ).run(
    s.id,
    s.userId || "local",
    s.profileId,
    s.title,
    s.service,
    s.tmdbId,
    s.currentSeason,
    s.currentEpisode,
    s.status,
    s.posterUrl,
    s.nextEpisodeReleaseDate,
    s.lastAiredDate,
    s.totalSeasons,
    s.totalEpisodes,
    s.tmdbData,
    s.isArchived,
    s.lastAcknowledgedEpisode,
    s.rating,
    s.comments,
    s.lastWatchedAt,
    s.createdAt || new Date().toISOString(),
    s.updatedAt || new Date().toISOString(),
  );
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
    s.updatedAt || new Date().toISOString(),
  );
}

function insertRecommendationRaw(r: any): void {
  db.prepare(
    `
    INSERT OR REPLACE INTO recommendations
    (id, userId, profileId, title, recommender, notes, service, tmdbId, posterUrl, createdAt)
    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
  `,
  ).run(
    r.id,
    r.userId || "local",
    r.profileId,
    r.title,
    r.recommender,
    r.notes,
    r.service,
    r.tmdbId,
    r.posterUrl,
    r.createdAt || new Date().toISOString(),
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
    (id, userId, profileId, name, friendProfileId, secret, updatedAt)
    VALUES (?, ?, ?, ?, ?, ?, ?)
  `,
  ).run(
    c.id,
    c.userId || "local",
    owningProfileId,
    c.name,
    friendId,
    c.secret,
    c.updatedAt || new Date().toISOString(),
  );
}

function insertNetworkPrefRaw(n: any): void {
  db.prepare(
    `
    INSERT OR REPLACE INTO network_preferences
    (userId, profileId, networkName, serviceName, updatedAt)
    VALUES (?, ?, ?, ?, ?)
  `,
  ).run(
    n.userId || "local",
    n.profileId,
    n.networkName,
    n.serviceName,
    n.updatedAt || new Date().toISOString(),
  );
}

export default router;
