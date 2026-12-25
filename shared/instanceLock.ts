/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Which MyTV process owns an installation: its database, its port and its mDNS name. The headless
// server (server.ts) and the desktop app (electron/main.ts) claim the same locks, so neither can
// start against what the other is using, and a second copy of either refuses before it touches
// anything. Here rather than under server/ because the Electron main process must not load server
// modules before it has settled DB_NAME (see `startApp`), and this one it needs first.
//
// - Each lock is a listener on 127.0.0.1, on a port worked out from what it guards. Only one process
//   can listen on a port, and the system frees it the moment the process ends, crash included, so a
//   lock is never left behind the way a pidfile is.
// - Lock ports are below the ones systems hand out for outgoing connections and "any free port"
//   (from 32768 on Linux, 49152 on Windows and macOS). Inside that range, whatever had been given a
//   lock's port at that moment kept MyTV from starting.
// - Each kind of lock has its own block of ports. In a shared one, an installation's own locks could
//   land on the same port, and it would always report another MyTV as running.
// - The holder greets whoever connects ("mytv"), so a start that finds the port taken can tell
//   another MyTV from some unrelated program that happens to hold it. Then it says "focus", which
//   brings a desktop app's window to the front.
// - A database is known by its real path, links resolved, so two paths to one file are one
//   database. Case is ignored only where the file system ignores it (Windows, macOS).
// - Windows reserves blocks of ports for Hyper-V, WSL and Docker, and a lock's port can land in one
//   (EACCES). That lock is then skipped with a warning: the server's own port still keeps two
//   copies apart, and only the "already running" message is lost.

import crypto from "crypto";
import fs from "fs";
import net from "net";
import path from "path";

export type InstanceClaim = { kind: keyof typeof FIRST_LOCK_PORT; key: string; label: string };

const GREETING = "mytv\n";
const KNOCK_TIMEOUT_MS = 1000;
const FIRST_LOCK_PORT = { db: 20000, port: 24000, mdns: 28000 };
const LOCK_PORTS_PER_KIND = 4000;

const caseInsensitive = process.platform === "win32" || process.platform === "darwin";

/** The lock on a database, by its real path, so links and relative paths name the same file. */
export function databaseClaim(file: string): InstanceClaim {
  const resolved = path.resolve(file);
  let real = resolved;
  try {
    real = fs.realpathSync(resolved);
  } catch {
    // Not created yet: its folder's real path, if that exists.
    try {
      real = path.join(fs.realpathSync(path.dirname(resolved)), path.basename(resolved));
    } catch {
      // Neither exists yet; the path as given is all there is.
    }
  }
  return {
    kind: "db",
    key: caseInsensitive ? real.toLowerCase() : real,
    label: `database ${resolved}`,
  };
}

export function portClaim(port: number): InstanceClaim {
  return { kind: "port", key: String(port), label: `port ${port}` };
}

/** The lock on an mDNS name, given without `.local`. */
export function mdnsClaim(name: string): InstanceClaim {
  const host = `${name}.local`;
  return { kind: "mdns", key: host.toLowerCase(), label: `mDNS name ${host}` };
}

export function lockPort(claim: InstanceClaim): number {
  const hash = crypto.createHash("sha256").update(`${claim.kind}:${claim.key}`).digest();
  return FIRST_LOCK_PORT[claim.kind] + (hash.readUInt32BE(0) % LOCK_PORTS_PER_KIND);
}

// Whether a MyTV holds `port`, asking it to bring its window to the front if it has one.
function knock(port: number): Promise<boolean> {
  return new Promise((resolve) => {
    let heard = "";
    const socket = net.createConnection({ port, host: "127.0.0.1" });
    const finish = (isMyTv: boolean) => {
      socket.destroy();
      resolve(isMyTv);
    };
    socket.setTimeout(KNOCK_TIMEOUT_MS, () => finish(false));
    socket.on("data", (chunk) => {
      heard += chunk.toString("utf8");
      if (heard.startsWith(GREETING)) {
        socket.end("focus", () => finish(true));
      } else if (heard.length >= GREETING.length) {
        finish(false);
      }
    });
    socket.on("error", () => finish(false));
  });
}

type LockResult =
  { owned: true; server: net.Server | null } | { owned: false; heldByMyTv: boolean; port: number };

function takeLock(claim: InstanceClaim, onKnock: () => void): Promise<LockResult> {
  const port = lockPort(claim);
  const server = net.createServer((socket) => {
    socket.on("error", () => {});
    socket.write(GREETING);
    socket.on("data", () => onKnock());
  });
  return new Promise((resolve, reject) => {
    server.once("error", async (err: NodeJS.ErrnoException) => {
      if (err.code === "EADDRINUSE") {
        resolve({ owned: false, heldByMyTv: await knock(port), port });
      } else if (err.code === "EACCES") {
        console.warn(
          `Port ${port}, which locks the ${claim.label}, is reserved by the system, so that lock is skipped.`,
        );
        resolve({ owned: true, server: null });
      } else {
        reject(err);
      }
    });
    server.once("listening", () => resolve({ owned: true, server }));
    server.listen(port, "127.0.0.1");
  });
}

export type InstanceOwnership =
  | { owned: true; release: () => void }
  | { owned: false; conflict: InstanceClaim; heldByMyTv: boolean; port: number };

/**
 * Takes every lock in [claims], or none: on the first one held elsewhere, the ones already taken
 * are let go. [onKnock] runs when another start finds this one holding a lock.
 */
export async function claimInstance(
  claims: InstanceClaim[],
  onKnock: () => void = () => {},
): Promise<InstanceOwnership> {
  const held: net.Server[] = [];
  const release = () => {
    for (const server of held.splice(0)) server.close();
  };
  for (const claim of claims) {
    const result = await takeLock(claim, onKnock);
    if (!result.owned) {
      release();
      return { owned: false, conflict: claim, heldByMyTv: result.heldByMyTv, port: result.port };
    }
    if (result.server) held.push(result.server);
  }
  return { owned: true, release };
}

/** What to tell the user when [ownership] says another process holds a lock. */
export function conflictMessage(ownership: Extract<InstanceOwnership, { owned: false }>): string {
  return ownership.heldByMyTv
    ? `Another MyTV is already using the ${ownership.conflict.label}.`
    : `Port ${ownership.port}, which MyTV uses to lock the ${ownership.conflict.label}, is held by another program.`;
}
