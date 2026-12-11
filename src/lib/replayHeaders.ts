/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Headers that let the server judge a request the web app queued offline and
// sends later (processSyncQueue in src/lib/api.ts) as it judges a device's
// pushed change. A live request carries neither, and is judged as made now.
//
// - EDITED_AT_HEADER: when the user made the edit, in epoch milliseconds. The
//   edit routes give each field to the newest edit of it
//   (server/services/fieldEdits.ts), so a change replayed hours later does
//   not beat edits made elsewhere in the meantime.
// - The generation headers: the profile's and the household source list's
//   sync generations (server/services/syncGenerations.ts). The server sends
//   both on every answer for a profile, the web app keeps the latest, and a
//   queued request carries the ones it was made under. The server refuses one
//   whose scope has been restored or wiped since, rather than applying it to
//   data the user never saw.
export const EDITED_AT_HEADER = "x-mytv-edited-at";
export const PROFILE_GENERATION_HEADER = "x-mytv-profile-generation";
export const HOUSEHOLD_GENERATION_HEADER = "x-mytv-household-generation";
