/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import protocol from "../../shared/protocol.json";

// The API protocol: the shapes of requests, responses and sync payloads that
// the server and its clients agree on. Every request from the web app and
// Flutter carries the version in a header, and the server refuses any other
// version (refuseOtherProtocol in server/protocol.ts), so an older client
// and a newer server, or the reverse, never read each other's data wrong.
// Edit shared/protocol.json, then run `npm run gen:shared-messages` to
// update Flutter's copy.
//
// Bump the version when a request, response or sync payload changes in a way
// the other side can't read as it is: a field renamed or removed, a value
// whose meaning or units change, or a new kind of row in sync (a client that
// doesn't know it skips it and never pulls it again). A new optional field
// doesn't need a bump: the server drops fields it doesn't know and the
// clients ignore them.
//
// A bump converts what each side has stored, so old shapes never travel: a
// server migration converts its rows and the sync log, a Flutter database
// upgrade step converts the device's rows and its queued changes, and a step
// in QUEUED_REQUEST_UPGRADES (src/lib/syncOperations.ts) converts the web
// app's offline queue. Each queued request keeps the version it was written
// under and is sent as that version, so without its step the server refuses
// it instead of reading it wrong.
export const API_PROTOCOL_VERSION: number = protocol.version;
export const API_PROTOCOL_HEADER: string = protocol.header;
