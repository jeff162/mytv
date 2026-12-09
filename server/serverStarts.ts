/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Each run of the server, numbered and given a random id, so a device can
// tell when the database was put back from a copy taken before a run it
// synced during: an SD card image, or a database file copied while the
// server was stopped. Nothing in the file records a restore, and a time or
// a bare counter cannot show one, because both come back with the copy and
// move on as usual. A remembered run can: a device keeps the number and id
// of the run it last synced during, and a server that has no such run, or a
// different one under that number, was put back from before it.
//
// A run is recorded the first time it is asked for, so a process that never
// serves a device leaves no row. Only the most recent KEEP_STARTS are kept;
// a device's run older than those cannot be checked, and says nothing.

import crypto from "crypto";
import { db } from "./db";

export interface ServerStart {
  number: number;
  id: string;
}

const KEEP_STARTS = 1000;

let current: ServerStart | null = null;

/** This run of the server, recorded on first use. */
export function currentServerStart(): ServerStart {
  if (current) return current;
  current = db.transaction(() => {
    const { latest } = db
      .prepare("SELECT COALESCE(MAX(number), 0) AS latest FROM server_starts")
      .get() as { latest: number };
    const start = { number: latest + 1, id: crypto.randomUUID() };
    db.prepare("INSERT INTO server_starts (number, id, startedAt) VALUES (?, ?, ?)").run(
      start.number,
      start.id,
      Date.now(),
    );
    db.prepare("DELETE FROM server_starts WHERE number <= ?").run(start.number - KEEP_STARTS);
    return start;
  })();
  return current;
}

/**
 * Whether the database has lost a run a device synced during: "lost" when
 * the server has no run under that number or a different one, "kept" when
 * it has that run, and "unknown" when the run is older than those kept.
 */
export function checkServerStart(known: ServerStart): "lost" | "kept" | "unknown" {
  const ours = currentServerStart();
  if (known.number > ours.number) return "lost";
  const row = db.prepare("SELECT id FROM server_starts WHERE number = ?").get(known.number) as
    { id: string } | undefined;
  if (!row) return "unknown";
  return row.id === known.id ? "kept" : "lost";
}

/** Forgets this process's run, so the next use records a new one. Tests only. */
export function resetServerStartForTesting(): void {
  current = null;
}
