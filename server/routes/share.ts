/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import { Router } from "express";
import crypto from "crypto";
import { db } from "../db";
import { authMiddleware, type AuthedRequest } from "../auth";
import {
  encryptBundle,
  parseEnvelope,
  decryptBundle,
  type ShareBundleData,
} from "../services/share";
import { getProfileShareSecret } from "../shareSecret";
import {
  classifyIncomingShow,
  findExistingMatch,
  findLibraryShowId,
  importIncomingShows,
} from "../services/shareImport";
import type {
  ContactRow,
  PendingRecommendationRow,
  PendingRecommendationWithSenderRow,
  ProfileRow,
  ShowRow,
} from "../db/types";

const router = Router();

router.get("/api/share/sent", authMiddleware, (req: AuthedRequest, res) => {
  try {
    const sent = db
      .prepare(
        "SELECT * FROM sent_recommendations WHERE recommendationId IN (SELECT id FROM recommendations WHERE profileId = ?)",
      )
      .all(req.profileId);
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
    if (
      !recipientProfileIds ||
      !Array.isArray(recipientProfileIds) ||
      recipientProfileIds.length === 0
    ) {
      return res.status(400).json({ error: "No recipients specified" });
    }

    // Verify shows belong to sender
    const placeholders = showIds.map(() => "?").join(",");
    const existing = db
      .prepare(`SELECT id FROM shows WHERE id IN (${placeholders}) AND profileId = ?`)
      .all(...showIds, req.profileId);
    if (existing.length !== showIds.length) {
      return res.status(400).json({ error: "Some shows not found or not owned by you" });
    }

    // Verify recipients exist (other profiles in same account)
    const recipientPlaceholders = recipientProfileIds.map(() => "?").join(",");
    const recipients = db
      .prepare(
        `SELECT id, name FROM profiles WHERE id IN (${recipientPlaceholders}) AND accountId = ?`,
      )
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

const notPendingError = "This recommendation was already accepted or declined.";

type SenderShow = Pick<ShowRow, "id" | "title" | "service" | "tmdbId" | "posterUrl">;

/**
 * The shows a household send names, in the order sent, as they are on the
 * sender's profile now. Shows the sender has deleted since are left out.
 */
function senderShows(pending: PendingRecommendationRow): SenderShow[] {
  const showIds: string[] = JSON.parse(pending.recommendationIds);
  const findShow = db.prepare(
    "SELECT id, title, service, tmdbId, posterUrl FROM shows WHERE id = ? AND profileId = ?",
  );
  return showIds
    .map((showId) => findShow.get(showId, pending.senderProfileId) as SenderShow | undefined)
    .filter((show): show is SenderShow => show != null);
}

router.get("/api/share/inbox", authMiddleware, (req: AuthedRequest, res) => {
  try {
    const pending = db
      .prepare(
        `
      SELECT pr.*, p.name as senderName
      FROM pending_recommendations pr
      JOIN profiles p ON pr.senderProfileId = p.id
      WHERE pr.recipientProfileId = ? AND pr.status = 'pending'
      ORDER BY pr.sentAt DESC
    `,
      )
      .all(req.profileId) as PendingRecommendationWithSenderRow[];

    // Each show says what the profile already has that the accept would
    // skip it for, so the user sees that before accepting.
    const enriched = pending.map((item) => ({
      ...item,
      shows: senderShows(item).map(({ id, title, posterUrl, service, tmdbId }) => ({
        id,
        title,
        posterUrl,
        service,
        existing: findExistingMatch(req.profileId!, { title, tmdbId }),
      })),
    }));

    res.json(enriched);
  } catch (e) {
    res.status(500).json({ error: e instanceof Error ? e.message : String(e) });
  }
});

// Accepting imports the shows the way a share code from the sender would
// be imported (see services/shareImport.ts), in one transaction with the
// status change, so a failure leaves the item pending and nothing imported.
router.post("/api/share/inbox/:id/accept", authMiddleware, (req: AuthedRequest, res) => {
  try {
    const { id } = req.params;
    const profileId = req.profileId!;

    const outcome = db.transaction((): { status: number; body: Record<string, unknown> } => {
      const pending = db
        .prepare(
          "SELECT * FROM pending_recommendations WHERE id = ? AND recipientProfileId = ? AND status = 'pending'",
        )
        .get(id, profileId) as PendingRecommendationRow | undefined;
      if (!pending) {
        return { status: 404, body: { error: notPendingError } };
      }
      const sender = db
        .prepare("SELECT name FROM profiles WHERE id = ?")
        .get(pending.senderProfileId) as Pick<ProfileRow, "name"> | undefined;
      if (!sender) {
        return { status: 400, body: { error: "Sender profile not found" } };
      }
      db.prepare("UPDATE pending_recommendations SET status = 'accepted' WHERE id = ?").run(id);

      const shows = senderShows(pending);

      // A sender who is also a friend is credited under the friend's name,
      // as a share code from them would be.
      const contact = db
        .prepare("SELECT id, name FROM contacts WHERE profileId = ? AND friendProfileId = ?")
        .get(profileId, pending.senderProfileId) as Pick<ContactRow, "id" | "name"> | undefined;

      const importedCount = importIncomingShows({
        accountId: req.accountId || "local",
        profileId,
        senderProfileId: pending.senderProfileId,
        contactId: contact?.id ?? null,
        recommender: contact?.name ?? sender.name,
        shows,
        requestMethod: req.method,
        requestUrl: req.originalUrl,
      });
      // Duplicates of what the profile already has.
      const skippedCount = shows.length - importedCount;
      return { status: 200, body: { success: true, importedCount, skippedCount } };
    })();

    res.status(outcome.status).json(outcome.body);
  } catch (e) {
    res.status(500).json({ error: e instanceof Error ? e.message : String(e) });
  }
});

router.post("/api/share/inbox/:id/decline", authMiddleware, (req: AuthedRequest, res) => {
  try {
    const { id } = req.params;
    // Only a waiting send can be declined, so a decline from a page that
    // still lists one accepted elsewhere does not overwrite the accept.
    const result = db
      .prepare(
        "UPDATE pending_recommendations SET status = 'declined' WHERE id = ? AND recipientProfileId = ? AND status = 'pending'",
      )
      .run(id, req.profileId);
    if (result.changes === 0) {
      return res.status(404).json({ error: notPendingError });
    }
    res.json({ success: true });
  } catch (e) {
    res.status(500).json({ error: e instanceof Error ? e.message : String(e) });
  }
});

router.post("/api/share/bundle", authMiddleware, (req: AuthedRequest, res) => {
  const { showIds, contactIds } = req.body;

  try {
    const mySecret = getProfileShareSecret(req.profileId);
    if (!mySecret) {
      return res.status(404).json({ error: "Profile not found." });
    }

    const placeholders = showIds.map(() => "?").join(",");
    const shows = db
      .prepare(
        `SELECT id, title, service, tmdbId, posterUrl, tmdbData FROM shows WHERE id IN (${placeholders}) AND profileId = ?`,
      )
      .all(...showIds, req.profileId) as Pick<
      ShowRow,
      "id" | "title" | "service" | "tmdbId" | "posterUrl" | "tmdbData"
    >[];

    const user = db.prepare("SELECT id, name FROM profiles WHERE id = ?").get(req.profileId) as
      Pick<ProfileRow, "id" | "name"> | undefined;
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

    const payload = encryptBundle(bundle, mySecret, req.profileId!);

    // Track who we sent each show to. The `sent_recommendations`
    // table's `recommendationId` column stores show IDs (the column
    // name predates the dual usage); the (recommendationId,
    // contactId) primary key keeps the rows idempotent so re-sending
    // the same bundle doesn't bloat the table.
    if (Array.isArray(contactIds) && contactIds.length > 0) {
      const validContactIds = (
        db
          .prepare(
            `SELECT id FROM contacts WHERE profileId = ? AND id IN (${contactIds.map(() => "?").join(",")})`,
          )
          .all(req.profileId, ...contactIds) as Pick<ContactRow, "id">[]
      ).map((r) => r.id);
      const insert = db.prepare(
        "INSERT OR IGNORE INTO sent_recommendations (recommendationId, contactId, sentAt) VALUES (?, ?, ?)",
      );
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

    // `bundle` is the readable contents of `payload`, so the client can show
    // what the friend will receive without the client building its own copy.
    res.json({ payload, bundle });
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
    const contact = db
      .prepare("SELECT * FROM contacts WHERE profileId = ? AND friendProfileId = ?")
      .get(req.profileId, envelope.senderId) as ContactRow | undefined;

    if (!contact) {
      return res.status(401).json({
        error: "Friend ID not recognized",
        unrecognizedProfileId: envelope.senderId,
        senderName: envelope.senderName || "A Friend",
      });
    }

    // Gather candidate keys: every secret stored against a contact in
    // this profile. Contacts are profile-scoped (v12), so Bob's
    // friends' secrets won't decrypt a bundle that landed on Alice's
    // profile.
    const candidateSecrets = new Set<string>();
    const contacts = db
      .prepare(
        "SELECT secret FROM contacts WHERE profileId = ? AND secret IS NOT NULL AND secret != ''",
      )
      .all(req.profileId) as Pick<ContactRow, "secret">[];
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
    if ("error" in result) {
      return res.status(401).json({
        error: `Unauthorized recommendation: Unable to decrypt bundle. Secret mismatch. (${result.error})`,
      });
    }
    const { shows } = result.bundle;
    const kinds = shows.map((show) =>
      classifyIncomingShow(req.profileId!, envelope.senderId, show),
    );

    if (isDryRun) {
      return res.json({
        success: true,
        preview: true,
        showsCount: shows.length,
        // Shows the import adds: brand new ones, plus ones this friend sent
        // before (a deliberate re-send, so it comes through again).
        newCount: kinds.filter((kind) => kind === "new").length,
        receivedBeforeCount: kinds.filter((kind) => kind === "receivedBefore").length,
        // Shows already in the recommendations or library, which it skips.
        duplicateCount: kinds.filter((kind) => kind === "duplicate").length,
        watchingCount: shows.filter(
          (show, index) => kinds[index] === "duplicate" && findLibraryShowId(req.profileId!, show),
        ).length,
        shows: shows.map((s) => ({ title: s.title, posterUrl: s.posterUrl })),
        from: contact.name,
      });
    }

    const importedCount = db.transaction(() =>
      importIncomingShows({
        accountId: req.accountId || "local",
        profileId: req.profileId!,
        senderProfileId: envelope.senderId,
        contactId: contact.id,
        recommender: contact.name,
        shows,
        requestMethod: req.method,
        requestUrl: req.originalUrl,
      }),
    )();

    res.json({ success: true, count: importedCount, from: contact.name });
  } catch (e: any) {
    console.error("Import error:", e);
    res.status(400).json({ error: "Invalid share bundle: " + e.message });
  }
});

/**
 * The received record for the active profile: every show a friend has sent,
 * keyed by the friend's profile id. Devices seed and repair their copy from
 * it; new rows reach them through the sync log.
 */
router.get("/api/share/received", authMiddleware, (req: AuthedRequest, res) => {
  const rows = db
    .prepare(
      "SELECT id, profileId, tmdbId, contactId, receivedAt, friendProfileId, title FROM received_recommendations WHERE profileId = ? ORDER BY receivedAt",
    )
    .all(req.profileId);
  res.json(rows);
});

export default router;
