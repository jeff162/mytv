/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// The systemd unit that starts the server at boot and restarts it after a crash
// (docs/backlog/server-packages.md → "Command-line tools"). One generator for both uses, so they
// cannot disagree: `--systemd-unit` prints it for the installation it runs from, and the `.deb` is
// built with it for its own command and user.
//
// - Settings stay in `.env`, not in the unit, so the service and a command typed in a shell read
//   the same ones, and changing one is a restart rather than printing the unit again.
// - NODE_ENV=production, because in a checkout the server otherwise serves the web app through
//   Vite's dev server, as `npm run dev` does.
// - Stopping sends SIGTERM to the whole unit, Caddy included; the server closes its database on it
//   and exits with 0, which `Restart=on-failure` leaves stopped.

import os from "os";

export interface SystemdUnitSettings {
  /** The command that starts the server: the executable, then its arguments. */
  command: string[];
  /** Where it starts, which a relative DB_NAME, CACHE_DIR or `.env` is read from. */
  workingDirectory: string;
  user: string;
}

// systemd expands `%` specifiers in both settings and `$` variables in the command line. A word
// with a space or quote is quoted, and a quoted word takes C escapes.
function escapeSpecifiers(value: string): string {
  return value.replace(/%/g, "%%");
}

function commandWord(word: string): string {
  const escaped = escapeSpecifiers(word).replace(/\$/g, "$$$$");
  if (escaped && !/[\s"'\\;]/.test(escaped)) return escaped;
  return `"${escaped.replace(/[\\"]/g, "\\$&").replace(/\n/g, "\\n").replace(/\t/g, "\\t")}"`;
}

export function buildSystemdUnit(settings: SystemdUnitSettings): string {
  return [
    "# MyTV's systemd unit, printed by `--systemd-unit`. Install it as root, as",
    "# /etc/systemd/system/mytv.service, then run `systemctl enable --now mytv`.",
    "[Unit]",
    "Description=MyTV household server",
    // mDNS answers with the address the machine had when the server started (server/mdns.ts),
    // so started before the network is up it would give devices 127.0.0.1 until restarted.
    "Wants=network-online.target",
    "After=network-online.target",
    "",
    "[Service]",
    `User=${settings.user}`,
    `WorkingDirectory=${escapeSpecifiers(settings.workingDirectory)}`,
    "Environment=NODE_ENV=production",
    `ExecStart=${settings.command.map(commandWord).join(" ")}`,
    "Restart=on-failure",
    "RestartSec=5",
    "",
    "[Install]",
    "WantedBy=multi-user.target",
    "",
  ].join("\n");
}

/**
 * The unit for the installation this process runs from: the same Node, options and entry point,
 * from the same folder, as the user running it. Throws when that user is root, since the unit
 * would then run the server as root.
 */
export function systemdUnitForThisProcess(): string {
  const { uid, username } = os.userInfo();
  if (uid === 0) {
    throw new Error(
      "Run --systemd-unit as the user the server should run as, not as root. Only installing the unit needs root.",
    );
  }
  return buildSystemdUnit({
    command: [process.execPath, ...process.execArgv, process.argv[1]],
    workingDirectory: process.cwd(),
    user: username,
  });
}
