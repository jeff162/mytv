/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Runs the Caddy an installation carries, so a household's HTTPS works without setting Caddy up
// (docs/architecture.md → "Local App Hosting"). The server starts it as a child process with the
// config from server/caddy.ts, restarts it if it exits, and stops it when the server stops. The
// headless Linux packages and the desktop app both run Caddy this way, so the two setups cannot
// drift apart.
//
// - Only an installation that says where its Caddy is runs one: MYTV_CADDY, which the packages set.
//   A checkout runs none unless it is set too (to a `npm run fetch:caddy` download, say), because
//   starting Caddy opens a port to the network and creates a certificate authority, which nobody
//   running `npm run dev` should get unasked.
// - RUN_BUNDLED_CADDY=false turns it off, for a household whose own Caddy serves MyTV's sites
//   (`--caddyfile`).
// - Each installation's Caddy has its own admin interface (`bundledAdmin`: a socket in its data
//   folder that only the server's user can reach), so several installations on one machine each
//   run theirs. A Caddy answering there with this installation's data folder is its own, left over
//   from a run that was killed before it could stop it, and it is stopped and replaced, so it runs
//   the current settings and is a child that stops with the server again. Anything else answering
//   there is left alone, and Caddy is not started.
// - On Windows the bundled Caddy has no admin interface, since Node cannot reach Caddy's socket
//   there and a port would be open to every program on the machine. Its process id is kept in its
//   data folder instead, and a Caddy left running is found by that id and this installation's
//   Caddy executable, and ended. Without an admin interface to ask, Caddy counts as up once it
//   listens on its ports.
// - A household's own Caddy (on CADDY_ADMIN_ADDRESS) is no obstacle unless it holds MyTV's ports.
//   The log mentions it, since the household may rather serve MyTV from it (`--caddyfile`).
// - What Caddy reports goes to the server's log, so a Caddy that will not start (a port already
//   taken, most often) is explained there. One that keeps failing as it starts is given up on after
//   a few tries rather than retried forever, filling the log with the same error.
// - On Windows `kill()` ends Caddy at once rather than asking it to stop. Nothing of Caddy's is lost
//   by that: its certificates are written when issued.

import { execFile, spawn, type ChildProcess } from "child_process";
import fs from "fs";
import net from "net";
import path from "path";

import { caddyAdmin } from "./caddyAdmin";
import {
  buildBundledCaddyfile,
  bundledAdmin,
  CADDY_ADMIN_ADDRESS,
  httpsUrls,
  readHttpsSettings,
  type BundledAdmin,
  type CaddyAdminAddress,
  type CaddyLink,
  type HttpsSettings,
} from "./caddy";

const STARTUP_TIMEOUT_MS = 15_000;
const STOP_TIMEOUT_MS = 10_000;
// A Caddy that exits is restarted after a delay that doubles each time, from the first to the
// last. One that ran for the steady time before exiting starts the count again; one that exited
// sooner the given number of times in a row is not restarted.
const RESTART_DELAYS_MS = { first: 1000, last: 60_000, steady: 60_000 };
const QUICK_EXITS_BEFORE_GIVING_UP = 5;
// Caddy warnings that say nothing to a household. Caddy gives this one for any admin interface
// not on a loopback address, which a socket in the data folder is not, and is meant to be.
const QUIET_MESSAGES = new Set(["admin endpoint on open interface; host checking disabled"]);

/** The configured Caddy executable, null when none is configured, or an error message. */
export function findBundledCaddy(): { file: string } | { error: string } | null {
  const configured = process.env.MYTV_CADDY?.trim();
  if (!configured) return null;
  const file = path.resolve(configured);
  if (!fs.existsSync(file)) {
    return { error: `MYTV_CADDY names ${file}, which does not exist, so Caddy is not started.` };
  }
  return { file };
}

function bundledCaddyTurnedOff(): boolean {
  return process.env.RUN_BUNDLED_CADDY?.trim().toLowerCase() === "false";
}

// Beside the database, so its certificate authority moves with it. Named `caddy` because that is
// the folder Caddy keeps under XDG_DATA_HOME (`bundledCaddyEnvironment`).
function bundledCaddyStorage(dataDir: string): string {
  return path.join(dataDir, "caddy");
}

/**
 * The environment the bundled Caddy runs in. Caddy keeps a few files outside its storage (its
 * instance id, and its config if it saved one) in folders it finds from the account's home folder,
 * which the server's account may not be able to write: the `.deb`'s sandbox hides /home, and an
 * account made before the package was installed may keep its home there. Caddy reads XDG_DATA_HOME
 * and XDG_CONFIG_HOME on every platform, so pointing both at the data folder puts those files in
 * the storage folder, as Caddy's own default does, whose storage is its data folder.
 */
export function bundledCaddyEnvironment(storageDir: string): NodeJS.ProcessEnv {
  const parent = path.dirname(storageDir);
  return { ...process.env, XDG_DATA_HOME: parent, XDG_CONFIG_HOME: parent };
}

// Where the bundled Caddy's process id is kept while it has no admin interface (Windows).
function pidFileIn(storageDir: string): string {
  return path.join(storageDir, "caddy.pid");
}

/**
 * How to learn about the Caddy serving this server's sites: the bundled one when this installation
 * runs it, and the household's own otherwise. Throws when the bundled one's admin interface cannot
 * be placed, in which case it is not started either.
 */
export function caddyLink(dataDir: string): CaddyLink {
  const found = findBundledCaddy();
  if (!found || "error" in found || bundledCaddyTurnedOff()) {
    return { admin: { host: CADDY_ADMIN_ADDRESS } };
  }
  const storageDir = bundledCaddyStorage(dataDir);
  const admin = bundledAdmin(storageDir);
  return admin ? { admin: admin.address } : { storageDir };
}

// The executable a process runs, or null when there is no such process or it cannot be told.
function executableOf(pid: number): Promise<string | null> {
  if (process.platform === "linux") {
    try {
      return Promise.resolve(fs.readlinkSync(`/proc/${pid}/exe`));
    } catch {
      return Promise.resolve(null);
    }
  }
  if (process.platform !== "win32") return Promise.resolve(null);
  return new Promise((resolve) =>
    execFile(
      "powershell.exe",
      [
        "-NoProfile",
        "-NonInteractive",
        "-Command",
        `(Get-Process -Id ${pid} -ErrorAction SilentlyContinue).Path`,
      ],
      { timeout: 10_000, windowsHide: true },
      (err, stdout) => resolve(err ? null : stdout.trim() || null),
    ),
  );
}

function samePath(a: string, b: string): boolean {
  const real = (file: string) => {
    try {
      return fs.realpathSync(file);
    } catch {
      return path.resolve(file);
    }
  };
  const [x, y] = [real(a), real(b)];
  return process.platform === "win32" ? x.toLowerCase() === y.toLowerCase() : x === y;
}

function isAlive(pid: number): boolean {
  try {
    process.kill(pid, 0);
    return true;
  } catch (err) {
    return (err as NodeJS.ErrnoException).code === "EPERM";
  }
}

/**
 * Ends the Caddy a killed run of this server left running, found by the process id it kept in
 * `pidFile` and checked to be running `executable`, so a process that has since been given the
 * same id is left alone. False when one is running and would not stop.
 */
export async function stopLeftOverCaddy(pidFile: string, executable: string): Promise<boolean> {
  let pid: number;
  try {
    pid = Number(fs.readFileSync(pidFile, "utf8").trim());
  } catch {
    return true;
  }
  if (!Number.isInteger(pid) || pid <= 0) return true;
  const running = await executableOf(pid);
  if (!running || !samePath(running, executable)) return true;
  console.log("🔒 Stopping a Caddy left running by an earlier start of this server.");
  try {
    process.kill(pid);
  } catch {
    // Gone in the meantime.
  }
  if (!(await waitFor(async () => !isAlive(pid), STOP_TIMEOUT_MS))) {
    console.error(
      `❌ The Caddy left running (process ${pid}) did not stop, so Caddy is not started.`,
    );
    return false;
  }
  return true;
}

// What an admin interface answers for /config/: undefined when nothing answers, and null when
// what answers is not a Caddy config.
async function runningConfig(admin?: CaddyAdminAddress): Promise<unknown> {
  const answer = await caddyAdmin("GET", "/config/", admin);
  if (!answer) return undefined;
  try {
    return answer.status === 200 ? JSON.parse(answer.body) : null;
  } catch {
    return null;
  }
}

async function waitFor(condition: () => Promise<boolean>, timeoutMs: number): Promise<boolean> {
  const deadline = performance.now() + timeoutMs;
  while (performance.now() < deadline) {
    if (await condition()) return true;
    await new Promise((resolve) => setTimeout(resolve, 250));
  }
  return false;
}

// Caddy writes JSON lines when its output is not a terminal; each becomes one line of the log.
function logCaddyOutput(stream: NodeJS.ReadableStream) {
  let pending = "";
  stream.setEncoding("utf8");
  stream.on("data", (chunk: string) => {
    pending += chunk;
    const lines = pending.split("\n");
    pending = lines.pop() ?? "";
    for (const line of lines) {
      if (!line.trim()) continue;
      try {
        const entry = JSON.parse(line) as { level?: string; msg?: string; error?: string };
        if (entry.msg && QUIET_MESSAGES.has(entry.msg)) continue;
        const text = [entry.msg, entry.error].filter(Boolean).join(": ");
        console.log(`🔒 Caddy ${entry.level ?? "log"}: ${text}`);
      } catch {
        console.log(`🔒 Caddy: ${line}`);
      }
    }
  });
}

function httpsPorts(settings: HttpsSettings): number[] {
  return settings.httpsPort === null
    ? [settings.flutterWebHttpsPort]
    : [settings.flutterWebHttpsPort, settings.httpsPort];
}

// The ports another program already listens on. Checked before Caddy starts because Caddy opens
// its ports so that another Caddy running as the same user can share them, and the kernel then
// hands each connection to either one: a second MyTV given the same HTTPS port, or a household's
// own Caddy already serving MyTV, would start without an error, and devices would see one
// authority's certificate on some connections and the other's on the rest.
async function portsInUse(ports: number[]): Promise<number[]> {
  const inUse = await Promise.all(
    ports.map(
      (port) =>
        new Promise<boolean>((resolve) => {
          const probe = net.createServer();
          probe.once("error", (err: NodeJS.ErrnoException) => resolve(err.code === "EADDRINUSE"));
          probe.listen(port, () => probe.close(() => resolve(false)));
        }),
    ),
  );
  return ports.filter((_, i) => inUse[i]);
}

function describeAddresses(settings: HttpsSettings): string {
  const phone = `the phone app on ${httpsUrls(settings, settings.flutterWebHttpsPort)}`;
  if (settings.httpsPort === null) return phone;
  return `${phone}, and the web app on ${httpsUrls(settings, settings.httpsPort)}`;
}

/**
 * Starts the installation's Caddy, if it has one. Never throws: the server runs without HTTPS
 * rather than not at all, and the log says why.
 */
export async function startBundledCaddy(dataDir: string): Promise<void> {
  const found = findBundledCaddy();
  if (!found) return;
  if ("error" in found) {
    console.error(`❌ ${found.error}`);
    return;
  }
  if (bundledCaddyTurnedOff()) {
    console.log("🔒 RUN_BUNDLED_CADDY=false, so the bundled Caddy is not started.");
    return;
  }

  let settings: HttpsSettings;
  let admin: BundledAdmin | null;
  const storageDir = bundledCaddyStorage(dataDir);
  const configFile = path.join(storageDir, "Caddyfile");
  try {
    settings = readHttpsSettings();
    admin = bundledAdmin(storageDir);
    fs.mkdirSync(storageDir, { recursive: true });
    fs.writeFileSync(configFile, buildBundledCaddyfile(settings, storageDir));
  } catch (err) {
    console.error(`❌ Caddy is not started: ${(err as Error).message}`);
    return;
  }

  const pidFile = pidFileIn(storageDir);
  const leftOver = admin ? await runningConfig(admin.address) : undefined;
  if (!admin) {
    if (!(await stopLeftOverCaddy(pidFile, found.file))) return;
  } else if (leftOver !== undefined) {
    const storage = (leftOver as { storage?: { root?: unknown } } | null)?.storage;
    if (storage?.root !== storageDir) {
      console.error(
        `❌ Another program answers on ${admin.label}, where this server's Caddy is reached, so Caddy is not started.`,
      );
      return;
    }
    console.log("🔒 Stopping a Caddy left running by an earlier start of this server.");
    // Whether it stopped is checked next, since it may close the connection as it stops.
    const address = admin.address;
    await caddyAdmin("POST", "/stop", address);
    if (
      !(await waitFor(async () => (await runningConfig(address)) === undefined, STOP_TIMEOUT_MS))
    ) {
      console.error(`❌ The Caddy left running did not stop, so Caddy is not started.`);
      return;
    }
  }
  if ((await runningConfig()) !== undefined) {
    console.log(
      `🔒 Another Caddy is running on this machine (its admin interface answers on ${CADDY_ADMIN_ADDRESS}). MyTV starts its own all the same; to serve MyTV from that one instead, add the output of --caddyfile to its config and set RUN_BUNDLED_CADDY=false.`,
    );
  }

  let child: ChildProcess | null = null;
  let stopping = false;
  let restartDelay = RESTART_DELAYS_MS.first;
  let quickExits = 0;
  process.on("exit", () => {
    stopping = true;
    child?.kill();
  });

  // After a start that failed or a Caddy that exited, `ranFor` ms after it was started.
  const retry = (reason: string, ranFor: number) => {
    if (ranFor >= RESTART_DELAYS_MS.steady) {
      restartDelay = RESTART_DELAYS_MS.first;
      quickExits = 0;
    } else if (++quickExits >= QUICK_EXITS_BEFORE_GIVING_UP) {
      console.error(
        `❌ ${reason}, and Caddy has failed ${quickExits} times in a row, so it is not started again. Restart MyTV once that is put right.`,
      );
      return;
    }
    console.error(`❌ ${reason}; starting Caddy again in ${restartDelay / 1000} s.`);
    setTimeout(() => void start(), restartDelay).unref();
    restartDelay = Math.min(restartDelay * 2, RESTART_DELAYS_MS.last);
  };

  const start = async () => {
    const startedAt = performance.now();
    const busy = await portsInUse(httpsPorts(settings));
    if (stopping) return;
    if (busy.length) {
      retry(`Port ${busy.join(" and ")} is already in use by another program`, 0);
      return;
    }
    const proc = spawn(found.file, ["run", "--config", configFile, "--adapter", "caddyfile"], {
      env: bundledCaddyEnvironment(storageDir),
      stdio: ["ignore", "pipe", "pipe"],
    });
    child = proc;
    if (!admin && proc.pid) {
      try {
        fs.writeFileSync(pidFile, String(proc.pid));
      } catch (err) {
        console.error(
          `❌ Caddy's process id could not be kept in ${pidFile}: ${(err as Error).message}`,
        );
      }
    }
    logCaddyOutput(proc.stdout!);
    logCaddyOutput(proc.stderr!);
    let exited = false;
    proc.on("error", (err) => {
      // Only a failure to start reaches here without an exit (no such file, not executable).
      exited = true;
      console.error(`❌ Caddy could not be started from ${found.file}: ${err.message}`);
    });
    proc.on("exit", (code, signal) => {
      exited = true;
      child = null;
      if (stopping) return;
      retry(`Caddy stopped (${signal ?? `exit code ${code}`})`, performance.now() - startedAt);
    });
    // Up once its admin interface answers, or with none, once it listens on all its ports.
    const up = admin
      ? async () => (await runningConfig(admin.address)) !== undefined
      : async () => (await portsInUse(httpsPorts(settings))).length === httpsPorts(settings).length;
    void waitFor(async () => exited || (await up()), STARTUP_TIMEOUT_MS).then((answered) => {
      if (exited) return;
      if (answered) console.log(`🔒 Caddy is serving ${describeAddresses(settings)}`);
      else if (admin) console.error(`❌ Caddy started but its admin interface has not answered.`);
      else console.error(`❌ Caddy started but is not listening on its ports.`);
    });
  };
  void start();
}
