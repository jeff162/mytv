/*
 * SPDX-License-Identifier: MIT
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
// `/api/export/recommendations` re-uses the share-bundle envelope
// (encrypted with the user's shared secret) — same wire format as
// `/api/share/bundle`, but the shows are *the user's whole library*
// rather than a hand-picked selection.

import { Router } from "express";
import crypto from "crypto";
import { db } from "../db";
import { authMiddleware, type AuthedRequest } from "../auth";
import { cleanupCachedImage } from "../imageCache";
import { encryptBundle, type ShareBundleData } from "../services/share";
import type {
  ContactRow,
  ProfileRow,
  RecommendationRow,
  ShowRow,
  SourceRow,
} from "../db/types";

const router = Router();

router.get("/api/export", authMiddleware, (req: AuthedRequest, res) => {
  try {
    const type = req.query.type; // can be 'shows' or 'all'
    const shows = db.prepare("SELECT * FROM shows WHERE profileId = ?").all(req.profileId);

    if (type === 'shows') {
      const payloadId = req.accountId === 'local' ? req.profileId : req.accountId;
      res.json({
        type: 'mytv-backup-shows',
        userId: payloadId,
        accountId: req.accountId,
        profileId: req.profileId,
        shows,
        sources: [],
        recommendations: [],
        contacts: [],
        networkPrefs: [],
        profile: null,
      });
      return;
    }

    const sources = db.prepare("SELECT * FROM sources WHERE profileId = ?").all(req.profileId);
    const recommendations = db.prepare("SELECT * FROM recommendations WHERE profileId = ?").all(req.profileId);
    const contacts = db.prepare("SELECT * FROM contacts WHERE userId = ?").all(req.accountId);
    const networkPrefs = db.prepare("SELECT * FROM network_preferences WHERE profileId = ?").all(req.profileId);

    const noAuth = process.env.AUTHORIZATION_REQUIRED !== 'true';
    let profile = null;
    if (noAuth || req.accountId === 'local') {
      profile = db.prepare("SELECT * FROM profiles WHERE id = ?").get(req.profileId) || null;
    }

    const payloadId = req.accountId === 'local' ? req.profileId : req.accountId;

    res.json({
      type: 'mytv-backup-all',
      userId: payloadId,
      accountId: req.accountId,
      profileId: req.profileId,
      shows,
      sources,
      recommendations,
      contacts,
      networkPrefs,
      profile,
    });
  } catch (e: any) {
    console.error("[ERROR] Export Data:", e);
    res.status(500).json({ error: e.message });
  }
});

router.post("/api/export/recommendations", authMiddleware, (req: AuthedRequest, res) => {
  try {
    const { mySecret } = req.body;
    if (!mySecret) return res.status(400).json({ error: "No shared secret available." });

    const shows = db.prepare("SELECT title, service, tmdbId, posterUrl, tmdbData FROM shows WHERE profileId = ?").all(req.profileId) as Pick<ShowRow, 'title' | 'service' | 'tmdbId' | 'posterUrl' | 'tmdbData'>[];
    const user = db.prepare("SELECT id, name FROM profiles WHERE id = ?").get(req.profileId) as Pick<ProfileRow, 'id' | 'name'> | undefined;
    const senderName = req.body.senderName || (user ? user.name : "A Friend");

    const bundle: ShareBundleData = {
      senderName,
      shows: shows.map(s => ({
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
    const envelope = JSON.parse(Buffer.from(armored.split('\n')[1], 'base64').toString('utf-8'));
    res.json(envelope);
  } catch (e: any) {
    res.status(500).json({ error: e.message });
  }
});

router.post("/api/import", authMiddleware, (req: AuthedRequest, res) => {
  const { shows = [], sources = [], recommendations = [], contacts = [], networkPrefs = [], profile, strategy = 'additive', recommenderName = 'Backup Import' } = req.body;

  try {
    db.transaction(() => {
      const noAuth = process.env.AUTHORIZATION_REQUIRED !== 'true';

      if (strategy === 'replace') {
        db.prepare("DELETE FROM shows WHERE profileId = ?").run(req.profileId);
        db.prepare("DELETE FROM sources WHERE profileId = ?").run(req.profileId);
        db.prepare("DELETE FROM recommendations WHERE profileId = ?").run(req.profileId);
        db.prepare("DELETE FROM network_preferences WHERE profileId = ?").run(req.profileId);
      }

      if (strategy === 'recommendations') {
        const insertRec = db.prepare(`
          INSERT INTO recommendations (id, userId, profileId, title, recommender, notes, service, tmdbId, posterUrl, createdAt)
          VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        `);

        for (const show of shows) {
          if (!show.tmdbId) continue;
          const existingShow = db.prepare("SELECT id FROM shows WHERE profileId = ? AND tmdbId = ?").get(req.profileId, show.tmdbId) as Pick<ShowRow, 'id'> | undefined;
          if (existingShow) continue;

          const existingRec = db.prepare("SELECT id, recommender FROM recommendations WHERE profileId = ? AND tmdbId = ?").get(req.profileId, show.tmdbId) as Pick<RecommendationRow, 'id' | 'recommender'> | undefined;
          if (existingRec) {
            if (existingRec.recommender && !existingRec.recommender.includes(recommenderName)) {
              const newRecommender = existingRec.recommender ? existingRec.recommender + ', ' + recommenderName : recommenderName;
              db.prepare("UPDATE recommendations SET recommender = ? WHERE id = ?").run(newRecommender, existingRec.id);
            }
            continue;
          }

          insertRec.run(
            crypto.randomUUID(), req.accountId, req.profileId, show.title, recommenderName, show.comments || '', show.service, show.tmdbId, show.posterUrl, new Date().toISOString(),
          );
        }
        return; // Stop here, don't import the rest
      }

      // Migrate shows (additive or replace)
      for (const show of shows) {
        if (strategy === 'additive') {
          // Check if show exists by tmdbId
          const existing = db.prepare("SELECT id, updatedAt FROM shows WHERE profileId = ? AND tmdbId = ?").get(req.profileId, show.tmdbId) as Pick<ShowRow, 'id' | 'updatedAt'> | undefined;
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
                show.currentSeason, show.currentEpisode, show.status, show.posterUrl, show.rating, show.comments, show.lastWatchedAt, show.updatedAt || new Date().toISOString(),
                show.totalSeasons, show.totalEpisodes, show.tmdbData, show.isArchived, show.lastAcknowledgedEpisode, existing.id,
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
          crypto.randomUUID(), req.accountId, req.profileId, show.title, show.service, show.tmdbId, show.currentSeason, show.currentEpisode, show.status, show.posterUrl, show.nextEpisodeReleaseDate, show.lastAiredDate, show.totalSeasons, show.totalEpisodes, show.tmdbData, show.isArchived, show.lastAcknowledgedEpisode, show.rating, show.comments, show.lastWatchedAt, show.createdAt, show.updatedAt || new Date().toISOString(),
        );
      }

      // Migrate sources
      for (const src of sources) {
        if (strategy === 'additive') {
          const existing = db.prepare("SELECT id, updatedAt FROM sources WHERE profileId = ? AND LOWER(name) = ?").get(req.profileId, src.name.toLowerCase()) as Pick<SourceRow, 'id' | 'updatedAt'> | undefined;
          if (existing) {
            const existingTime = existing.updatedAt ? new Date(existing.updatedAt).getTime() : 0;
            const newTime = src.updatedAt ? new Date(src.updatedAt).getTime() : Date.now();
            if (newTime > existingTime) {
              db.prepare("UPDATE sources SET type = ?, isActive = ?, networkName = ?, aliasForSourceId = ?, providedBySourceId = ?, suspendedAt = ?, updatedAt = ? WHERE id = ?").run(
                src.type, src.isActive, src.networkName, src.aliasForSourceId || null, src.providedBySourceId || null, src.suspendedAt || null, src.updatedAt || new Date().toISOString(), existing.id,
              );
            }
            continue;
          }
        }

        db.prepare("INSERT OR REPLACE INTO sources (id, userId, profileId, name, type, isActive, networkName, aliasForSourceId, providedBySourceId, suspendedAt, updatedAt) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)").run(
          crypto.randomUUID(), req.accountId, req.profileId, src.name, src.type, src.isActive, src.networkName, src.aliasForSourceId || null, src.providedBySourceId || null, src.suspendedAt || null, src.updatedAt || new Date().toISOString(),
        );
      }

      // Migrate recommendations
      for (const rec of recommendations) {
        if (strategy === 'additive') {
          const existing = db.prepare("SELECT id FROM recommendations WHERE profileId = ? AND tmdbId = ?").get(req.profileId, rec.tmdbId) as Pick<RecommendationRow, 'id'> | undefined;
          if (existing) continue; // Basic additive for recommendations
        }
        db.prepare("INSERT OR REPLACE INTO recommendations (id, userId, profileId, title, recommender, notes, service, tmdbId, posterUrl, createdAt) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)").run(
          crypto.randomUUID(), req.accountId, req.profileId, rec.title, rec.recommender, rec.notes, rec.service, rec.tmdbId, rec.posterUrl, rec.createdAt,
        );
      }

      // Migrate contacts
      for (const contact of contacts) {
        if (strategy === 'additive') {
          const existing = db.prepare("SELECT id FROM contacts WHERE userId = ? AND LOWER(name) = ?").get(req.accountId, contact.name.toLowerCase()) as Pick<ContactRow, 'id'> | undefined;
          if (existing) continue; // Assume name is unique enough per user
        }
        // Backward compatible with old backups that used `profileId`
        // for what is now `friendProfileId` on this table.
        const friendId = contact.friendProfileId ?? contact.profileId ?? null;
        db.prepare("INSERT OR REPLACE INTO contacts (id, userId, name, friendProfileId, secret, updatedAt) VALUES (?, ?, ?, ?, ?, ?)").run(
          crypto.randomUUID(), req.accountId, contact.name, friendId, contact.secret, contact.updatedAt || new Date().toISOString(),
        );
      }

      // Migrate network prefs
      for (const pref of networkPrefs) {
        db.prepare("INSERT OR REPLACE INTO network_preferences (userId, profileId, networkName, serviceName, updatedAt) VALUES (?, ?, ?, ?, ?)").run(
          req.accountId, req.profileId, pref.networkName, pref.serviceName, pref.updatedAt || new Date().toISOString(),
        );
      }

      // Update profile when running without auth (or for the local sentinel account)
      if ((noAuth || req.accountId === 'local') && profile && profile.id === req.profileId) {
        db.prepare("UPDATE profiles SET name = ?, avatar = ? WHERE id = ?").run(profile.name, profile.avatar, req.profileId);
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
    const shows = db.prepare("SELECT posterUrl FROM shows WHERE profileId = ?").all(req.profileId) as Pick<ShowRow, 'posterUrl'>[];
    const recs = db.prepare("SELECT posterUrl FROM recommendations WHERE profileId = ?").all(req.profileId) as Pick<RecommendationRow, 'posterUrl'>[];
    const imagesToClean = [...shows.map(s => s.posterUrl), ...recs.map(r => r.posterUrl)].filter(Boolean);

    db.transaction(() => {
      db.prepare("DELETE FROM shows WHERE profileId = ?").run(req.profileId);
      db.prepare("DELETE FROM sources WHERE profileId = ?").run(req.profileId);
      db.prepare("DELETE FROM recommendations WHERE profileId = ?").run(req.profileId);
      db.prepare("DELETE FROM network_preferences WHERE profileId = ?").run(req.profileId);
      // Leave contacts, as they are account-level.
    })();

    imagesToClean.forEach(cleanupCachedImage);

    res.json({ success: true });
  } catch (e: any) {
    console.error("[ERROR] Delete Data:", e);
    res.status(500).json({ error: e.message });
  }
});

export default router;
