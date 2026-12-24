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
//   - With `keepWaitingSends`, the household sends waiting to or from it,
//     for a profile taken local (server/services/profileTakeLocal.ts),
//     which goes on taking and making them as a private profile.
//
// Add a table here when it gains a column keyed by a profile id.

import { db } from "../db";

export function deleteProfileRows(
  profileId: string,
  { keepWaitingSends = false }: { keepWaitingSends?: boolean } = {},
): void {
  db.transaction(() => {
    db.prepare("DELETE FROM shows WHERE profileId = ?").run(profileId);
    db.prepare("DELETE FROM recommendations WHERE profileId = ?").run(profileId);
    db.prepare("DELETE FROM contacts WHERE profileId = ?").run(profileId);
    // Its own source list. The household list is keyed by
    // HOUSEHOLD_SOURCE_SCOPE_ID and stays.
    db.prepare("DELETE FROM sources WHERE profileId = ?").run(profileId);
    db.prepare("DELETE FROM received_recommendations WHERE profileId = ?").run(profileId);
    db.prepare("DELETE FROM sent_recommendations WHERE profileId = ?").run(profileId);
    // Deleting the shows and recommendations took their recommender rows
    // already (createRecommenderTriggers); this also takes one whose
    // parent was missing, as a hand-edited full backup can leave.
    db.prepare("DELETE FROM recommenders WHERE profileId = ?").run(profileId);
    db.prepare("DELETE FROM episode_marks WHERE profileId = ?").run(profileId);
    if (!keepWaitingSends) {
      db.prepare(
        "DELETE FROM pending_recommendations WHERE senderProfileId = ? OR recipientProfileId = ?",
      ).run(profileId, profileId);
    }
    db.prepare("DELETE FROM sync_operations WHERE profileId = ?").run(profileId);
    db.prepare("DELETE FROM sync_tombstones WHERE profileId = ?").run(profileId);
    db.prepare("DELETE FROM combined_copies WHERE profileId = ?").run(profileId);
    db.prepare("DELETE FROM sync_devices WHERE profileId = ?").run(profileId);
    db.prepare("DELETE FROM sync_log_floors WHERE profileId = ?").run(profileId);
    db.prepare("DELETE FROM sync_field_edits WHERE profileId = ?").run(profileId);
    db.prepare("DELETE FROM profiles WHERE id = ?").run(profileId);
  })();
}
