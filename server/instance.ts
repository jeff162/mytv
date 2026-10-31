/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Server-wide instance GUID. Populated lazily on first read so
// brand-new installs and pre-migration databases both work without
// special-casing. Surfaced via /api/config and embedded in every
// backup payload so the import flow can warn when a backup looks
// like it came from a different MyTV install.
//
// Restoring a backup with a mismatched GUID is allowed (the user
// confirms past the warning), and the backup's GUID overwrites the
// target's. That can leave two systems holding the same GUID — an
// accepted trade-off, since the alternative (forcing GUID
// preservation on the target) would defeat the "this backup is
// authoritative" semantics of replace mode.

import crypto from "crypto";
import { db } from "./db";
import type { InstanceRow } from "./db/types";

let cached: string | null = null;

export function getInstanceId(): string {
  if (cached) return cached;
  const row = db.prepare("SELECT instanceId FROM instance WHERE singleton = 1").get() as Pick<InstanceRow, "instanceId"> | undefined;
  if (row?.instanceId) {
    cached = row.instanceId;
    return cached;
  }
  const fresh = crypto.randomUUID();
  db.prepare("INSERT INTO instance (singleton, instanceId) VALUES (1, ?)").run(fresh);
  cached = fresh;
  return cached;
}

export function setInstanceId(id: string): void {
  db.prepare(`
    INSERT INTO instance (singleton, instanceId, createdAt) VALUES (1, ?, CURRENT_TIMESTAMP)
    ON CONFLICT(singleton) DO UPDATE SET instanceId = excluded.instanceId
  `).run(id);
  cached = id;
}

// Human display label (MYTV_SERVER_NAME) and mDNS hostname label
// (MDNS_NAME, without `.local`). Unlike the instance GUID these are
// configuration, not identity: shown in /api/config, mDNS announcements
// and backups so people can recognise a server, never used to match one.
export function getServerName(): string {
  return (process.env.MYTV_SERVER_NAME || 'MyTV').trim() || 'MyTV';
}

export function getMdnsName(): string {
  return process.env.MDNS_NAME || 'mytv';
}
