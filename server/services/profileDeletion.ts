/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Removing a profile from the server removes every row keyed by its id,
// because nothing can use rows for a profile that no longer exists, and
// some never go away on their own: the sync log is purged only up to the
// oldest active device's cursor, and a deleted profile has no devices.
//
// Kept on purpose:
//   - Its sync generation (`sync_generations`). Generations only go up
//     (server/services/syncGenerations.ts). A device that kept its copy
//     of the profile can add it back under the same id, and a generation
//     that fell back to 0 would make that device ask about a reset that
//     never happened.
//   - Other profiles' records that name it, such as a received record
//     from it as a friend. Those belong to the other profile.
//
// Add a table here when it gains a column keyed by a profile id.

import { db } from "../db";

export function deleteProfileRows(profileId: string): void {
  db.transaction(() => {
    // Links and sent records are keyed by the show, recommendation or
    // contact they point at, so they go before the rows that identify them.
    const ownShows = "SELECT id FROM shows WHERE profileId = ?";
    const ownRecs = "SELECT id FROM recommendations WHERE profileId = ?";
    const ownContacts = "SELECT id FROM contacts WHERE profileId = ?";
    db.prepare(
      `DELETE FROM show_recommenders WHERE showId IN (${ownShows}) OR contactId IN (${ownContacts})`,
    ).run(profileId, profileId);
    db.prepare(
      `DELETE FROM recommendation_recommenders WHERE recommendationId IN (${ownRecs}) OR contactId IN (${ownContacts})`,
    ).run(profileId, profileId);
    // `recommendationId` holds show ids for sends from the library.
    db.prepare(
      `DELETE FROM sent_recommendations
       WHERE recommendationId IN (${ownShows})
          OR recommendationId IN (${ownRecs})
          OR contactId IN (${ownContacts})`,
    ).run(profileId, profileId, profileId);

    db.prepare("DELETE FROM shows WHERE profileId = ?").run(profileId);
    db.prepare("DELETE FROM recommendations WHERE profileId = ?").run(profileId);
    db.prepare("DELETE FROM contacts WHERE profileId = ?").run(profileId);
    // Its own source list. The household list is keyed by
    // HOUSEHOLD_SOURCE_SCOPE_ID and stays.
    db.prepare("DELETE FROM sources WHERE profileId = ?").run(profileId);
    db.prepare("DELETE FROM received_recommendations WHERE profileId = ?").run(profileId);
    db.prepare(
      "DELETE FROM pending_recommendations WHERE senderProfileId = ? OR recipientProfileId = ?",
    ).run(profileId, profileId);
    db.prepare("DELETE FROM sync_operations WHERE profileId = ?").run(profileId);
    db.prepare("DELETE FROM sync_tombstones WHERE profileId = ?").run(profileId);
    db.prepare("DELETE FROM sync_devices WHERE profileId = ?").run(profileId);
    db.prepare("DELETE FROM sync_log_floors WHERE profileId = ?").run(profileId);
    db.prepare("DELETE FROM sync_field_edits WHERE profileId = ?").run(profileId);
    db.prepare("DELETE FROM profiles WHERE id = ?").run(profileId);
  })();
}
