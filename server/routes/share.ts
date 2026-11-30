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
import { listReceived, listSent } from "../services/profileSnapshot";
import {
  findHouseholdMember,
  listRecipients,
  planHouseholdSend,
  readOfferedShows,
  sentShows,
} from "../services/householdShare";
import { registerPrivateProfile, unregisterPrivateProfile } from "../services/privateProfiles";
import { recordSentShares } from "../services/sentRecord";
import {
  classifyIncomingShow,
  findExistingMatch,
  findLibraryShowId,
  importIncomingShows,
  readIncomingShows,
} from "../services/shareImport";
import type {
  ContactRow,
  PendingRecommendationRow,
  PendingRecommendationWithSenderRow,
  ProfileRow,
  ShowRow,
} from "../db/types";

const router = Router();

/**
 * The sent record for the active profile: every show the user said they
 * sent a friend, keyed by the friend's profile id. The web reads it for
 * the Tag Friends step; devices seed their copy from the sync snapshot.
 */
router.get("/api/share/sent", authMiddleware, (req: AuthedRequest, res) => {
  res.json(listSent(req.profileId));
});

/**
 * Records that the user sent the shows to the friends (contacts), once
 * they have copied the code. Returns the rows, so the client can read
 * the record without fetching it again.
 */
router.post("/api/share/sent", authMiddleware, (req: AuthedRequest, res) => {
  const { showIds, contactIds } = req.body;
  try {
    if (!Array.isArray(showIds) || showIds.length === 0) {
      return res.status(400).json({ error: "No shows specified" });
    }
    if (!Array.isArray(contactIds) || contactIds.length === 0) {
      return res.status(400).json({ error: "No friends specified" });
    }
    const shows = ownShows(req.profileId!, showIds);
    const friendProfileIds = (
      db
        .prepare(
          `SELECT friendProfileId FROM contacts WHERE profileId = ? AND friendProfileId IS NOT NULL AND id IN (${contactIds.map(() => "?").join(",")})`,
        )
        .all(req.profileId, ...contactIds) as Pick<ContactRow, "friendProfileId">[]
    ).map((row) => row.friendProfileId!);
    const sent = db.transaction(() =>
      recordSentShares({
        accountId: req.accountId || "local",
        profileId: req.profileId!,
        shows,
        friendProfileIds,
        requestMethod: req.method,
        requestUrl: req.originalUrl,
      }),
    )();
    res.json({ success: true, sent });
  } catch (e) {
    res.status(500).json({ error: e instanceof Error ? e.message : String(e) });
  }
});

type OwnShow = Pick<ShowRow, "id" | "title" | "service" | "mediaType" | "tmdbId" | "posterUrl">;

/** The sender's own shows among `showIds`, in that order. */
function ownShows(profileId: string, showIds: string[]): OwnShow[] {
  const placeholders = showIds.map(() => "?").join(",");
  const rows = db
    .prepare(
      `SELECT id, title, service, mediaType, tmdbId, posterUrl FROM shows WHERE id IN (${placeholders}) AND profileId = ?`,
    )
    .all(...showIds, profileId) as OwnShow[];
  const byId = new Map(rows.map((row) => [row.id, row]));
  return showIds.map((id) => byId.get(id)).filter((row): row is OwnShow => row != null);
}

/**
 * The other household members (household profiles and registered private
 * profiles) among `recipientProfileIds`, in that order.
 */
function householdRecipients(req: AuthedRequest, recipientProfileIds: unknown[]): string[] {
  return recipientProfileIds.filter(
    (id): id is string =>
      typeof id === "string" &&
      id !== req.profileId &&
      findHouseholdMember(req.accountId!, id) != null,
  );
}

/**
 * The share secret of another profile in this household, for a friend
 * added from that profile's share code. The client offers to fill it in
 * and saves it only if the user says yes. A private profile's secret stays
 * on its device, so only household profiles have one here.
 */
router.get("/api/share/household-secret/:profileId", authMiddleware, (req: AuthedRequest, res) => {
  const profileId = req.params.profileId;
  const member = findHouseholdMember(req.accountId!, profileId);
  const secret =
    member && !member.private && profileId !== req.profileId
      ? getProfileShareSecret(profileId)
      : null;
  if (!secret) return res.status(404).json({ error: "Not a profile in this household" });
  res.json({ shareSecret: secret });
});

/**
 * Everyone the active profile can send to: the household's profiles and
 * the private profiles registered from devices, each marked `private`.
 */
router.get("/api/share/recipients", authMiddleware, (req: AuthedRequest, res) => {
  res.json(listRecipients(req.accountId!, req.profileId));
});

/**
 * Registers a private profile by identity (name, picture, device name) so
 * the household can send to it and it can send, or updates that. Its
 * device calls this whenever it connects, so repeating it is safe.
 */
router.put("/api/share/private-profiles/:id", authMiddleware, (req: AuthedRequest, res) => {
  const result = registerPrivateProfile(req.accountId!, req.params.id, req.body ?? {});
  if (!result.ok) return res.status(result.status).json({ error: result.error });
  res.json(result.profile);
});

/**
 * Removes a private profile's registration and the sends waiting to or
 * from it: from its device when the profile is deleted there, or from the
 * web for a device that is gone.
 */
router.delete("/api/share/private-profiles/:id", authMiddleware, (req: AuthedRequest, res) => {
  if (!unregisterPrivateProfile(req.accountId!, req.params.id)) {
    return res.status(404).json({ error: "No private profile is registered with this id." });
  }
  res.json({ success: true });
});

/**
 * Which of the offered shows each recipient already has, for the marks
 * in the Household tab's show list. The same rule decides what a send
 * leaves out, so the marks say what will happen.
 */
router.post("/api/share/household-check", authMiddleware, (req: AuthedRequest, res) => {
  const { recipientProfileIds } = req.body;
  const shows = readOfferedShows(req.body.shows);
  try {
    if (!shows || !Array.isArray(recipientProfileIds)) {
      return res.status(400).json({ error: "Shows and recipients are required" });
    }
    const plan = planHouseholdSend(shows, householdRecipients(req, recipientProfileIds));
    res.json({
      recipients: plan.recipients.map(({ profileId, has }) => ({ profileId, has })),
    });
  } catch (e) {
    res.status(500).json({ error: e instanceof Error ? e.message : String(e) });
  }
});

/**
 * Sends shows to other household members. The send carries the shows as
 * they are now, as a share code does, since a private sender's shows are
 * not on the server. A recipient gets only the shows they do not already
 * have, and one left with nothing gets no send and is reported as
 * skipped, so the result says who got something.
 */
router.post("/api/share/send-local", authMiddleware, (req: AuthedRequest, res) => {
  const { recipientProfileIds } = req.body;
  const shows = readOfferedShows(req.body.shows);

  try {
    if (!shows || shows.length === 0) {
      return res.status(400).json({ error: "No shows specified" });
    }
    if (
      !recipientProfileIds ||
      !Array.isArray(recipientProfileIds) ||
      recipientProfileIds.length === 0
    ) {
      return res.status(400).json({ error: "No recipients specified" });
    }

    if (!findHouseholdMember(req.accountId!, req.profileId!)) {
      return res.status(400).json({ error: "This profile isn't known to this server." });
    }
    const recipients = householdRecipients(req, recipientProfileIds);
    if (recipients.length !== recipientProfileIds.filter((id) => id !== req.profileId).length) {
      return res.status(400).json({ error: "Some recipients not found" });
    }

    const insert = db.prepare(`
      INSERT INTO pending_recommendations (id, senderProfileId, recipientProfileId, shows)
      VALUES (?, ?, ?, ?)
    `);
    const outcome = db.transaction(() => {
      const plan = planHouseholdSend(shows, recipients);
      const sent: Array<{ profileId: string; showCount: number }> = [];
      const skipped: string[] = [];
      for (const recipient of plan.recipients) {
        if (recipient.send.length === 0) {
          skipped.push(recipient.profileId);
          continue;
        }
        insert.run(
          crypto.randomUUID(),
          req.profileId,
          recipient.profileId,
          JSON.stringify(recipient.send),
        );
        sent.push({ profileId: recipient.profileId, showCount: recipient.send.length });
      }
      return { sent, skipped };
    })();

    res.json({ success: true, ...outcome });
  } catch (e) {
    res.status(500).json({ error: e instanceof Error ? e.message : String(e) });
  }
});

const notPendingError = "This recommendation was already handled or no longer exists.";
const privateRecipientError = "A private profile accepts household sends on its device.";

router.get("/api/share/inbox", authMiddleware, (req: AuthedRequest, res) => {
  try {
    const pending = db
      .prepare(
        `
      SELECT pr.*, COALESCE(p.name, pp.name, 'Someone') as senderName
      FROM pending_recommendations pr
      LEFT JOIN profiles p ON pr.senderProfileId = p.id
      LEFT JOIN private_profiles pp ON pr.senderProfileId = pp.id
      WHERE pr.recipientProfileId = ?
      ORDER BY pr.sentAt DESC
    `,
      )
      .all(req.profileId) as PendingRecommendationWithSenderRow[];

    // Each show says what the profile already has that the accept would
    // skip it for, so the user sees that before accepting. A private
    // profile's lists are on its device, which marks them itself.
    const enriched = pending.map((item) => ({
      ...item,
      shows: sentShows(item).map((show) => ({
        ...show,
        existing: findExistingMatch(req.profileId!, show),
      })),
    }));

    res.json(enriched);
  } catch (e) {
    res.status(500).json({ error: e instanceof Error ? e.message : String(e) });
  }
});

// Accepting imports the shows the way a share code from the sender would
// be imported (see services/shareImport.ts), in one transaction with
// deleting the send, so a failure leaves it waiting and nothing imported.
router.post("/api/share/inbox/:id/accept", authMiddleware, (req: AuthedRequest, res) => {
  try {
    const { id } = req.params;
    const profileId = req.profileId!;

    const outcome = db.transaction((): { status: number; body: Record<string, unknown> } => {
      const pending = db
        .prepare("SELECT * FROM pending_recommendations WHERE id = ? AND recipientProfileId = ?")
        .get(id, profileId) as PendingRecommendationRow | undefined;
      if (!pending) {
        return { status: 404, body: { error: notPendingError } };
      }
      // Its lists are on its device, which imports the send itself and
      // then reports it received.
      if (findHouseholdMember(req.accountId!, profileId)?.private) {
        return { status: 409, body: { error: privateRecipientError } };
      }
      const sender = findHouseholdMember(req.accountId!, pending.senderProfileId);
      if (!sender) {
        return { status: 400, body: { error: "Sender profile not found" } };
      }
      db.prepare("DELETE FROM pending_recommendations WHERE id = ?").run(id);

      const shows = sentShows(pending);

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

// A private profile's device has imported the send (with the share-code
// rules, as accept does), so the send goes. Repeating it after a lost
// response finds it gone, which the device treats as done.
router.post("/api/share/inbox/:id/received", authMiddleware, (req: AuthedRequest, res) => {
  try {
    if (!findHouseholdMember(req.accountId!, req.profileId!)?.private) {
      return res.status(400).json({ error: "Only a private profile reports a send received." });
    }
    const result = db
      .prepare("DELETE FROM pending_recommendations WHERE id = ? AND recipientProfileId = ?")
      .run(req.params.id, req.profileId);
    if (result.changes === 0) {
      return res.status(404).json({ error: notPendingError });
    }
    res.json({ success: true });
  } catch (e) {
    res.status(500).json({ error: e instanceof Error ? e.message : String(e) });
  }
});

router.post("/api/share/inbox/:id/decline", authMiddleware, (req: AuthedRequest, res) => {
  try {
    const { id } = req.params;
    const result = db
      .prepare("DELETE FROM pending_recommendations WHERE id = ? AND recipientProfileId = ?")
      .run(id, req.profileId);
    if (result.changes === 0) {
      return res.status(404).json({ error: notPendingError });
    }
    res.json({ success: true });
  } catch (e) {
    res.status(500).json({ error: e instanceof Error ? e.message : String(e) });
  }
});

// Builds a Friends share code. Nothing is recorded here: a code can be
// built and dropped, so the sent record is written when the user copies
// it (`POST /api/share/sent`).
router.post("/api/share/bundle", authMiddleware, (req: AuthedRequest, res) => {
  const { showIds } = req.body;

  try {
    const mySecret = getProfileShareSecret(req.profileId);
    if (!mySecret) {
      return res.status(404).json({ error: "Profile not found." });
    }

    const shows = ownShows(req.profileId!, showIds);

    const user = db.prepare("SELECT id, name FROM profiles WHERE id = ?").get(req.profileId) as
      Pick<ProfileRow, "id" | "name"> | undefined;
    const senderName = req.body.senderName || (user ? user.name : "A Friend");

    const bundle: ShareBundleData = {
      senderName,
      shows: shows.map((s) => ({
        title: s.title,
        service: s.service,
        mediaType: s.mediaType,
        tmdbId: s.tmdbId,
        posterUrl: s.posterUrl,
      })),
      timestamp: Date.now(),
    };

    const payload = encryptBundle(bundle, mySecret, req.profileId!);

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
    if ("error" in result && !contact.secret?.trim()) {
      // The friend was saved without a secret, so nothing could open it.
      // `senderName` lets the client keep these fields (src/lib/api.ts).
      return res.status(401).json({
        error: `You added ${contact.name} without their shared secret, so this code can't be opened. Paste ${contact.name}'s friend invite here to finish adding them.`,
        missingSecret: true,
        friendProfileId: envelope.senderId,
        senderName: contact.name,
      });
    }
    if ("error" in result) {
      return res.status(401).json({
        error: `Unauthorized recommendation: Unable to decrypt bundle. Secret mismatch. (${result.error})`,
      });
    }
    const shows = readIncomingShows(Array.isArray(result.bundle.shows) ? result.bundle.shows : []);
    if (!shows) {
      return res.status(400).json({
        error:
          "This share code holds a title this version of MyTV can't read. Update MyTV and try again.",
      });
    }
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
        shows: shows.map((s) => ({
          title: s.title,
          mediaType: s.mediaType,
          posterUrl: s.posterUrl,
        })),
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
  res.json(listReceived(req.profileId));
});

export default router;
