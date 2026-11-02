/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import { Router } from "express";
import crypto from "crypto";
import { db } from "../db";
import { authMiddleware, type AuthedRequest } from "../auth";
import { encryptBundle, parseEnvelope, decryptBundle, type ShareBundleData } from "../services/share";
import type {
  ContactRow,
  PendingRecommendationRow,
  PendingRecommendationWithSenderRow,
  ProfileRow,
  RecommendationRow,
  ShowRow,
} from "../db/types";

const router = Router();

router.get("/api/share/sent", authMiddleware, (req: AuthedRequest, res) => {
  try {
    const sent = db.prepare("SELECT * FROM sent_recommendations WHERE recommendationId IN (SELECT id FROM recommendations WHERE profileId = ?)").all(req.profileId);
    res.json(sent);
  } catch (e) {
    res.status(500).json({ error: e instanceof Error ? e.message : String(e) });
  }
});

router.post("/api/share/send-local", authMiddleware, (req: AuthedRequest, res) => {
  const { showIds, recipientProfileIds } = req.body;

  try {
    if (!showIds || !Array.isArray(showIds) || showIds.length === 0) {
      return res.status(400).json({ error: "No shows specified" });
    }
    if (!recipientProfileIds || !Array.isArray(recipientProfileIds) || recipientProfileIds.length === 0) {
      return res.status(400).json({ error: "No recipients specified" });
    }

    // Verify shows belong to sender
    const placeholders = showIds.map(() => '?').join(',');
    const existing = db.prepare(`SELECT id FROM shows WHERE id IN (${placeholders}) AND profileId = ?`)
      .all(...showIds, req.profileId);
    if (existing.length !== showIds.length) {
      return res.status(400).json({ error: "Some shows not found or not owned by you" });
    }

    // Verify recipients exist (other profiles in same account)
    const recipientPlaceholders = recipientProfileIds.map(() => '?').join(',');
    const recipients = db.prepare(`SELECT id, name FROM profiles WHERE id IN (${recipientPlaceholders}) AND accountId = ?`)
      .all(...recipientProfileIds, req.accountId);
    if (recipients.length !== recipientProfileIds.length) {
      return res.status(400).json({ error: "Some recipients not found" });
    }

    // Create pending recommendations for each recipient
    const insert = db.prepare(`
      INSERT INTO pending_recommendations (id, senderProfileId, recipientProfileId, recommendationIds)
      VALUES (?, ?, ?, ?)
    `);

    for (const recipientId of recipientProfileIds) {
      if (recipientId === req.profileId) continue; // Don't send to self
      const id = crypto.randomUUID();
      insert.run(id, req.profileId, recipientId, JSON.stringify(showIds));
    }

    res.json({ success: true, sentTo: recipients.length });
  } catch (e) {
    res.status(500).json({ error: e instanceof Error ? e.message : String(e) });
  }
});

router.get("/api/share/inbox", authMiddleware, (req: AuthedRequest, res) => {
  try {
    const pending = db.prepare(`
      SELECT pr.*, p.name as senderName
      FROM pending_recommendations pr
      JOIN profiles p ON pr.senderProfileId = p.id
      WHERE pr.recipientProfileId = ? AND pr.status = 'pending'
      ORDER BY pr.sentAt DESC
    `).all(req.profileId) as PendingRecommendationWithSenderRow[];

    // Enrich with show details for pending local share items
    const enriched = pending.map(item => {
      const showIds: string[] = JSON.parse(item.recommendationIds);
      const placeholders = showIds.map(() => '?').join(',');
      const shows = db.prepare(`SELECT id, title, posterUrl, service FROM shows WHERE id IN (${placeholders})`)
        .all(...showIds);
      return { ...item, shows };
    });

    res.json(enriched);
  } catch (e) {
    res.status(500).json({ error: e instanceof Error ? e.message : String(e) });
  }
});

router.post("/api/share/inbox/:id/accept", authMiddleware, (req: AuthedRequest, res) => {
  try {
    const { id } = req.params;
    
    // Get the pending recommendation
    const pending = db.prepare("SELECT * FROM pending_recommendations WHERE id = ? AND recipientProfileId = ? AND status = 'pending'")
      .get(id, req.profileId) as PendingRecommendationRow | undefined;
    if (!pending) {
      return res.status(404).json({ error: "Pending recommendation not found" });
    }

    // Get sender's profile name
    const sender = db.prepare("SELECT name FROM profiles WHERE id = ?").get(pending.senderProfileId) as Pick<ProfileRow, 'name'> | undefined;
    if (!sender) {
      return res.status(400).json({ error: "Sender profile not found" });
    }

    // Mark as accepted
    db.prepare("UPDATE pending_recommendations SET status = 'accepted' WHERE id = ?").run(id);

    // Import the shows as recommendations for the recipient
    const showIds = JSON.parse(pending.recommendationIds);
    let importedCount = 0;
    const insertRecRecommender = db.prepare(`
      INSERT OR IGNORE INTO recommendation_recommenders (recommendationId, contactId)
      VALUES (?, ?)
    `);

    for (const showId of showIds) {
      const show = db.prepare("SELECT * FROM shows WHERE id = ?").get(showId) as ShowRow | undefined;
      if (!show) {
        continue;
      }

      const existing = db.prepare("SELECT id FROM recommendations WHERE profileId = ? AND ((tmdbId = ? AND tmdbId IS NOT NULL) OR LOWER(title) = LOWER(?))")
        .get(req.profileId, show.tmdbId, show.title) as Pick<RecommendationRow, 'id'> | undefined;
      if (existing) {
        insertRecRecommender.run(existing.id, pending.senderProfileId);
        continue;
      }

      const newId = crypto.randomUUID();
      db.prepare(`
        INSERT INTO recommendations (id, userId, profileId, title, recommender, notes, service, tmdbId, posterUrl)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
      `).run(newId, req.accountId, req.profileId, show.title, `Local: ${sender.name}`, null, show.service, show.tmdbId, show.posterUrl);
      insertRecRecommender.run(newId, pending.senderProfileId);
      importedCount++;
    }

    res.json({ success: true, importedCount });
  } catch (e) {
    res.status(500).json({ error: e instanceof Error ? e.message : String(e) });
  }
});

router.post("/api/share/inbox/:id/decline", authMiddleware, (req: AuthedRequest, res) => {
  try {
    const { id } = req.params;
    const result = db.prepare("UPDATE pending_recommendations SET status = 'declined' WHERE id = ? AND recipientProfileId = ?")
      .run(id, req.profileId);
    if (result.changes === 0) {
      return res.status(404).json({ error: "Pending recommendation not found" });
    }
    res.json({ success: true });
  } catch (e) {
    res.status(500).json({ error: e instanceof Error ? e.message : String(e) });
  }
});

router.post("/api/share/bundle", authMiddleware, (req: AuthedRequest, res) => {
  const { showIds, mySecret, contactIds } = req.body;

  try {
    if (!mySecret) {
      return res.status(400).json({ error: "No shared secret available to generate bundle." });
    }

    const placeholders = showIds.map(() => '?').join(',');
    const shows = db.prepare(`SELECT id, title, service, tmdbId, posterUrl, tmdbData FROM shows WHERE id IN (${placeholders}) AND profileId = ?`)
      .all(...showIds, req.profileId) as Pick<ShowRow, 'id' | 'title' | 'service' | 'tmdbId' | 'posterUrl' | 'tmdbData'>[];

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

    const payload = encryptBundle(bundle, mySecret, req.profileId!);

    // Track who we sent each show to. The `sent_recommendations`
    // table's `recommendationId` column stores show IDs (the column
    // name predates the dual usage); the (recommendationId,
    // contactId) primary key keeps the rows idempotent so re-sending
    // the same bundle doesn't bloat the table.
    if (Array.isArray(contactIds) && contactIds.length > 0) {
      const validContactIds = (db.prepare(`SELECT id FROM contacts WHERE profileId = ? AND id IN (${contactIds.map(() => '?').join(',')})`)
        .all(req.profileId, ...contactIds) as Pick<ContactRow, 'id'>[]).map(r => r.id);
      const insert = db.prepare("INSERT OR IGNORE INTO sent_recommendations (recommendationId, contactId, sentAt) VALUES (?, ?, ?)");
      const sentAt = Date.now();
      const insertMany = db.transaction(() => {
        for (const show of shows) {
          for (const cid of validContactIds) {
            insert.run(show.id, cid, sentAt);
          }
        }
      });
      insertMany();
    }

    res.json({ payload });
  } catch (e) {
    res.status(500).json({ error: String(e) });
  }
});

router.post("/api/share/import", authMiddleware, (req: AuthedRequest, res) => {
  try {
    const envelope = parseEnvelope(req.body.payload);
    if (!envelope) {
      return res.status(400).json({ error: "Invalid share bundle format." });
    }

    const isDryRun = req.body.dryRun === true;

    // Lookup contact by senderId in the plaintext envelope. Scoped
    // to the active profile because contacts are now profile-scoped
    // (v12) — Alice's friend list is independent from Bob's.
    const contact = db.prepare("SELECT * FROM contacts WHERE profileId = ? AND friendProfileId = ?")
      .get(req.profileId, envelope.senderId) as ContactRow | undefined;

    if (!contact) {
      return res.status(401).json({
        error: "Friend ID not recognized",
        unrecognizedProfileId: envelope.senderId,
        senderName: envelope.senderName || 'A Friend',
      });
    }

    // Gather candidate keys: the secret the user claims, plus every
    // secret stored against any contact in this profile. Slightly
    // tighter than before — pre-v12 we'd try every secret in the
    // account; now Bob's secrets won't accidentally decrypt a
    // bundle that happened to land on Alice's profile.
    const candidateSecrets = new Set<string>();
    const mySecret = req.body.mySecret;
    if (mySecret) {
      candidateSecrets.add(mySecret);
      candidateSecrets.add(mySecret.trim());
    }

    const contacts = db.prepare("SELECT secret FROM contacts WHERE profileId = ? AND secret IS NOT NULL AND secret != ''").all(req.profileId) as Pick<ContactRow, 'secret'>[];
    for (const c of contacts) {
      if (!c.secret) continue;
      candidateSecrets.add(c.secret);
      candidateSecrets.add(c.secret.trim());
    }
    if (contact.secret) {
      candidateSecrets.add(contact.secret);
      candidateSecrets.add(contact.secret.trim());
    }

    const result = decryptBundle(envelope, candidateSecrets);
    if ('error' in result) {
      return res.status(401).json({ error: `Unauthorized recommendation: Unable to decrypt bundle. Secret mismatch. (${result.error})` });
    }
    const { shows } = result.bundle;

    if (isDryRun) {
      let newCount = 0;
      let duplicateCount = 0;
      let watchingCount = 0;
      for (const show of shows) {
        const existingRec = db.prepare("SELECT id FROM recommendations WHERE profileId = ? AND ((tmdbId = ? AND tmdbId IS NOT NULL) OR LOWER(title) = LOWER(?))").get(req.profileId, show.tmdbId, show.title) as Pick<RecommendationRow, 'id'> | undefined;
        const existingShow = db.prepare("SELECT id FROM shows WHERE profileId = ? AND tmdbId = ?").get(req.profileId, show.tmdbId) as Pick<ShowRow, 'id'> | undefined;
        const alreadyReceived = db.prepare("SELECT id FROM received_recommendations WHERE profileId = ? AND tmdbId = ? AND contactId = ?").get(req.profileId, show.tmdbId, contact.id) as { id: string } | undefined;
        if (existingRec || existingShow || alreadyReceived) {
          duplicateCount++;
          if (existingShow) watchingCount++;
        } else {
          newCount++;
        }
      }
      return res.json({
        success: true,
        preview: true,
        showsCount: shows.length,
        newCount,
        duplicateCount,
        watchingCount,
        shows: shows.map((s) => ({ title: s.title, posterUrl: s.posterUrl })),
        from: contact.name,
      });
    }

    let importedCount = 0;
    const insertRec = db.prepare(`
      INSERT INTO recommendations (id, userId, profileId, title, recommender, notes, service, tmdbId, posterUrl)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
    `);
    const insertReceived = db.prepare(`
      INSERT INTO received_recommendations (id, userId, profileId, tmdbId, contactId)
      VALUES (?, ?, ?, ?, ?)
    `);
    const insertRecRecommender = db.prepare(`
      INSERT OR IGNORE INTO recommendation_recommenders (recommendationId, contactId)
      VALUES (?, ?)
    `);
    const insertShowRecommender = db.prepare(`
      INSERT OR IGNORE INTO show_recommenders (showId, contactId)
      VALUES (?, ?)
    `);

    for (const show of shows) {
      // Always record as received
      insertReceived.run(crypto.randomUUID(), req.accountId, req.profileId, show.tmdbId, contact.id);

      const existingRec = db.prepare("SELECT id FROM recommendations WHERE profileId = ? AND ((tmdbId = ? AND tmdbId IS NOT NULL) OR LOWER(title) = LOWER(?))").get(req.profileId, show.tmdbId, show.title) as Pick<RecommendationRow, 'id'> | undefined;
      const existingShow = db.prepare("SELECT id FROM shows WHERE profileId = ? AND tmdbId = ?").get(req.profileId, show.tmdbId) as Pick<ShowRow, 'id'> | undefined;

      if (existingRec) {
        // Add recommender to existing recommendation
        insertRecRecommender.run(existingRec.id, contact.id);
        continue;
      }

      if (existingShow) {
        // Add recommender to existing show
        insertShowRecommender.run(existingShow.id, contact.id);
        continue;
      }

      // Create new recommendation. The bundle shape has no `notes`
      // field, so we always pass null for that column.
      const recId = crypto.randomUUID();
      insertRec.run(recId, req.accountId, req.profileId, show.title, contact.name, null, show.service ?? null, show.tmdbId ?? null, show.posterUrl ?? null);
      insertRecRecommender.run(recId, contact.id);
      importedCount++;
    }

    res.json({ success: true, count: importedCount, from: contact.name });
  } catch (e: any) {
    console.error("Import error:", e);
    res.status(400).json({ error: "Invalid share bundle: " + e.message });
  }
});

export default router;
