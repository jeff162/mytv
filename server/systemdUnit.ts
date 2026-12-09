/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// The systemd unit that starts the server at boot and restarts it after a crash
// (docs/architecture.md → "Headless Linux server packages"). One generator for both uses, so they
// cannot disagree: `--systemd-unit` prints it for the installation it runs from, and the `.deb` is
// built with it for its own command and user (scripts/packServer.js).
//
// - A package's server starts through its `mytv` command (MYTV_COMMAND, which the command sets),
//   not the Node and entry point it ran with, because the command is what chooses the data folder
//   and settings file. A unit that ran Node directly would start a server with neither.
// - The `.deb` installs and enables its own unit and runs the server as its `mytv` user
//   (MYTV_SERVICE_USER), so printing another there is refused rather than leaving two units.
//
// - Settings stay in `.env`, not in the unit, so the service and a command typed in a shell read
//   the same ones, and changing one is a restart rather than printing the unit again.
// - NODE_ENV=production, because in a checkout the server otherwise serves the web app through
//   Vite's dev server, as `npm run dev` does.
// - Stopping sends SIGTERM to the whole unit, Caddy included; the server closes its database on it
//   and exits with 0, which `Restart=on-failure` leaves stopped.
//
// - The `.deb`'s unit is sandboxed (`sandbox`), so a flaw in the server or a library it uses reaches
//   no more than MyTV's own data: the rest of the system is read-only, home folders and devices are
//   hidden, and the process can gain no privileges. Writes go only to the folders named, so a
//   DB_NAME or CACHE_DIR outside them fails. Only the `.deb` has fixed folders; a unit printed by
//   `--systemd-unit` runs wherever its user installed it and keeps data wherever its settings say,
//   so it is left as its user's to harden.
// - Caddy runs inside the same sandbox. It needs no capabilities, since its ports are above 1024.

import os from "os";

export interface SystemdUnitSettings {
  /** Comment lines at the top, saying where the unit came from and how it is installed. */
  comment: string[];
  /** The command that starts the server: the executable, then its arguments. */
  command: string[];
  /** Variables set for the server, beside NODE_ENV. */
  environment?: Record<string, string>;
  /** Where it starts, which a relative DB_NAME, CACHE_DIR or `.env` is read from. */
  workingDirectory: string;
  user: string;
  /** Sandbox the service, letting it write only in these folders. */
  sandbox?: { writablePaths: string[] };
}

// systemd expands `%` specifiers in both settings and `$` variables in the command line. A word
// with a space or quote is quoted, and a quoted word takes C escapes.
function escapeSpecifiers(value: string): string {
  return value.replace(/%/g, "%%");
}

function quoted(escaped: string): string {
  if (escaped && !/[\s"'\\;]/.test(escaped)) return escaped;
  return `"${escaped.replace(/[\\"]/g, "\\$&").replace(/\n/g, "\\n").replace(/\t/g, "\\t")}"`;
}

function commandWord(word: string): string {
  return quoted(escapeSpecifiers(word).replace(/\$/g, "$$$$"));
}

// Environment= expands specifiers but not variables, so a `$` stays as it is.
function assignment(name: string, value: string): string {
  return quoted(escapeSpecifiers(`${name}=${value}`));
}

function sandboxSettings({ writablePaths }: { writablePaths: string[] }): string[] {
  return [
    "NoNewPrivileges=yes",
    "CapabilityBoundingSet=",
    "ProtectSystem=strict",
    `ReadWritePaths=${writablePaths.map((folder) => quoted(escapeSpecifiers(folder))).join(" ")}`,
    "ProtectHome=yes",
    "PrivateTmp=yes",
    "PrivateDevices=yes",
    "ProtectKernelTunables=yes",
    "ProtectKernelModules=yes",
    "ProtectKernelLogs=yes",
    "ProtectControlGroups=yes",
    "ProtectClock=yes",
    "ProtectHostname=yes",
    "ProtectProc=invisible",
    // Netlink is how Node lists the network interfaces that mDNS answers on.
    "RestrictAddressFamilies=AF_UNIX AF_INET AF_INET6 AF_NETLINK",
    "RestrictNamespaces=yes",
    "RestrictRealtime=yes",
    "RestrictSUIDSGID=yes",
    "LockPersonality=yes",
    "SystemCallArchitectures=native",
    // A refused call fails with an error the server can log, rather than killing it.
    "SystemCallFilter=@system-service",
    "SystemCallErrorNumber=EPERM",
    // MemoryDenyWriteExecute is left out: V8 compiles JavaScript into memory it then runs.
  ];
}

export function buildSystemdUnit(settings: SystemdUnitSettings): string {
  const environment = { NODE_ENV: "production", ...settings.environment };
  return [
    ...settings.comment.map((line) => `# ${line}`),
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
    ...Object.entries(environment).map(([name, value]) => `Environment=${assignment(name, value)}`),
    `ExecStart=${settings.command.map(commandWord).join(" ")}`,
    "Restart=on-failure",
    "RestartSec=5",
    ...(settings.sandbox ? sandboxSettings(settings.sandbox) : []),
    "",
    "[Install]",
    "WantedBy=multi-user.target",
    "",
  ].join("\n");
}

/**
 * The unit for the installation this process runs from: the same command, from the same folder, as
 * the user running it. Throws when that user is root, since the unit would then run the server as
 * root, and in the `.deb`, which installed its own.
 */
export function systemdUnitForThisProcess(): string {
  if (process.env.MYTV_SERVICE_USER) {
    throw new Error(
      "This package installed and enabled its own unit, mytv.service, so it needs no other. Manage it with `systemctl`, and read its log with `journalctl -u mytv`.",
    );
  }
  const { uid, username } = os.userInfo();
  if (uid === 0) {
    throw new Error(
      "Run --systemd-unit as the user the server should run as, not as root. Only installing the unit needs root.",
    );
  }
  const packageCommand = process.env.MYTV_COMMAND;
  const dataDir = process.env.MYTV_DATA_DIR;
  return buildSystemdUnit({
    comment: [
      "MyTV's systemd unit, printed by `--systemd-unit`. Install it as root, as",
      "/etc/systemd/system/mytv.service, then run `systemctl enable --now mytv`.",
    ],
    // The packages' `mytv` command shows its usage without an option.
    command: packageCommand
      ? [packageCommand, "--server"]
      : [process.execPath, ...process.execArgv, process.argv[1]],
    // The command finds the data folder from the environment it runs in, which under systemd
    // lacks a shell's XDG_DATA_HOME, so the unit names the folder this command chose.
    environment: packageCommand && dataDir ? { MYTV_DATA_DIR: dataDir } : {},
    workingDirectory: process.cwd(),
    user: username,
  });
}
