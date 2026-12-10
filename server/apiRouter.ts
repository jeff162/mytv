/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import { Router } from "express";

// Every API router is made here, so all of them match paths case-sensitively.
// Express matches routes regardless of case by default, while the checks that
// run before the routes compare `req.path` as written (`refuseOtherProtocol`
// tests for `/api/`), so `/API/export` once skipped the protocol check and
// still reached the export route. With routing that matches case, a path the
// checks don't recognize reaches no route either. `server/tests/protocol.test.ts`
// checks every router in `buildApi` is made this way.
export function apiRouter(): Router {
  return Router({ caseSensitive: true });
}
