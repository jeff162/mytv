/*
 * SPDX-License-Identifier: MIT
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import { Router } from "express";
import crypto from "crypto";
import { db } from "../db";
import { authMiddleware, type AuthedRequest } from "../auth";
import { encryptBundle, parseEnvelope, decryptBundle, type ShareBundleData } from "../services/share";

const router = Router();

router.post("/api/share/bundle", authMiddleware, (req: AuthedRequest, res) => {
  const { showIds, mySecret } = req.body;

  try {
    if (!mySecret) {
      return res.status(400).json({ error: "No shared secret available to generate bundle." });
    }

    const placeholders = showIds.map(() => '?').join(',');
    const shows = db.prepare(`SELECT title, service, tmdbId, posterUrl, tmdbData FROM shows WHERE id IN (${placeholders}) AND profileId = ?`)
      .all(...showIds, req.profileId) as any[];

    const user = db.prepare("SELECT id, name FROM profiles WHERE id = ?").get(req.profileId) as any;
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

    // Lookup contact by senderId in the plaintext envelope
    const contact = db.prepare("SELECT * FROM contacts WHERE userId = ? AND friendProfileId = ?")
      .get(req.accountId, envelope.senderId) as any;

    if (!contact) {
      return res.status(401).json({
        error: "Friend ID not recognized",
        unrecognizedProfileId: envelope.senderId,
        senderName: envelope.senderName || 'A Friend',
      });
    }

    // Gather candidate keys: the secret the user claims, plus every
    // secret stored against any contact in this account.
    const candidateSecrets = new Set<string>();
    const mySecret = req.body.mySecret;
    if (mySecret) {
      candidateSecrets.add(mySecret);
      candidateSecrets.add(mySecret.trim());
    }

    const contacts = db.prepare("SELECT secret FROM contacts WHERE userId = ? AND secret IS NOT NULL AND secret != ''").all(req.accountId) as any[];
    for (const c of contacts) {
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
      for (const show of shows) {
        const existing = db.prepare("SELECT id FROM recommendations WHERE profileId = ? AND ((tmdbId = ? AND tmdbId IS NOT NULL) OR LOWER(title) = LOWER(?))").get(req.profileId, show.tmdbId, show.title) as any;
        if (existing) duplicateCount++;
        else newCount++;
      }
      return res.json({
        success: true,
        preview: true,
        showsCount: shows.length,
        newCount,
        duplicateCount,
        shows: shows.map((s) => ({ title: s.title, posterUrl: s.posterUrl })),
        from: contact.name,
      });
    }

    let importedCount = 0;
    const insert = db.prepare(`
      INSERT INTO recommendations (id, userId, profileId, title, recommender, notes, service, tmdbId, posterUrl)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
    `);

    for (const show of shows) {
      const existing = db.prepare("SELECT id, recommender FROM recommendations WHERE profileId = ? AND ((tmdbId = ? AND tmdbId IS NOT NULL) OR LOWER(title) = LOWER(?))").get(req.profileId, show.tmdbId, show.title) as any;
      if (existing) {
        if (existing.recommender && !existing.recommender.includes(contact.name)) {
          const newRecommender = existing.recommender + ', ' + contact.name;
          db.prepare("UPDATE recommendations SET recommender = ? WHERE id = ?").run(newRecommender, existing.id);
        }
        continue;
      }

      insert.run(crypto.randomUUID(), req.accountId, req.profileId, show.title, contact.name, (show as any).notes ?? null, show.service ?? null, show.tmdbId ?? null, show.posterUrl ?? null);
      importedCount++;
    }

    res.json({ success: true, count: importedCount, from: contact.name });
  } catch (e: any) {
    console.error("Import error:", e);
    res.status(400).json({ error: "Invalid share bundle: " + e.message });
  }
});

export default router;
