/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Start at login for the desktop app on Windows and macOS, off unless the user turns it on (the
// tray's Start at Login, and the switch in Settings). Each start this way passes LOGIN_ARGUMENT, so
// MyTV goes straight to the tray instead of opening its window.
//
// - Windows: a value in the user's Run key (HKCU\...\CurrentVersion\Run), written and read with
//   reg.exe, which every Windows has. The installed app and the zip use different value names, so
//   a household with both keeps the two choices apart. Turning it on also removes the value Task
//   Manager writes under StartupApproved when someone disables an entry there, as that would keep
//   the entry from running.
// - macOS: a LaunchAgent in ~/Library/LaunchAgents, which launchd runs at login. Electron's own
//   login item (SMAppService) can pass no arguments, so a login start could not be told apart, and
//   it depends on how the app is signed; the Mac build is only ad-hoc signed. macOS lists the agent
//   under Login Items → Allow in the Background, where it can be turned off as well.
// - The entry names the program by its path. The zip's folder, or the Mac app, can be moved, so at
//   each start an entry whose program no longer exists is pointed at this copy (`repairLoginItem`).
//   An entry naming another copy that still exists is left alone: that copy is the one that starts.
// - A Mac app run from Downloads without being moved runs from a random path that is gone after a
//   restart (App Translocation), so start at login is refused there with a message to move it.
//
// Nothing here imports Electron or touches the system by itself; electron/main.ts passes in what it
// needs, so the pieces that build and read the entries are tested on their own
// (server/tests/loginItem.test.ts).

import fs from "fs";
import os from "os";
import path from "path";
import { execFileSync } from "child_process";

/** Passed to MyTV by every start at login, so it starts hidden in the tray. */
export const LOGIN_ARGUMENT = "--mytv-login";

const RUN_KEY = "HKCU\\Software\\Microsoft\\Windows\\CurrentVersion\\Run";
const STARTUP_APPROVED_KEY =
  "HKCU\\Software\\Microsoft\\Windows\\CurrentVersion\\Explorer\\StartupApproved\\Run";
const MAC_AGENT_LABEL = "com.mytv.app.login";

export type LoginItemState = {
  /** Start at login can be turned on for this copy. */
  available: boolean;
  /** A start at login runs this copy. */
  on: boolean;
  /** Why it cannot be turned on, when it is not available. */
  reason?: string;
};

export type LoginItemContext = {
  platform: NodeJS.Platform;
  /** The program a start at login runs: MyTV.exe, or the Mac app's executable. */
  execPath: string;
  /** The Windows zip rather than the installed app. */
  portable: boolean;
  /** The home folder holding the macOS LaunchAgent; the user's own unless a test gives one. */
  home?: string;
};

/** The Run value's name on Windows. */
export function windowsValueName(portable: boolean): string {
  return portable ? "MyTV (portable)" : "MyTV";
}

/** The command the Run value holds: the program, quoted, and the login argument. */
export function windowsRunCommand(execPath: string): string {
  return `"${execPath}" ${LOGIN_ARGUMENT}`;
}

/**
 * The program a Run value names, from `reg query` output, or null when the value is not there.
 * reg prints the value as `    <name>    REG_SZ    <data>`.
 */
export function parseRegQuery(output: string, name: string): string | null {
  for (const line of output.split(/\r?\n/)) {
    const trimmed = line.trim();
    if (!trimmed.startsWith(name)) continue;
    const match = trimmed.slice(name.length).match(/^\s+REG_(?:EXPAND_)?SZ\s+(.*)$/);
    if (!match) continue;
    return programFromCommand(match[1]);
  }
  return null;
}

function programFromCommand(command: string): string {
  const quoted = command.match(/^"([^"]*)"/);
  if (quoted) return quoted[1];
  return command.split(/\s+/)[0];
}

/** The LaunchAgent that starts MyTV at login on macOS. */
export function macAgentPlist(execPath: string): string {
  const escape = (text: string) =>
    text.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
  return `<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>${MAC_AGENT_LABEL}</string>
  <key>ProgramArguments</key>
  <array>
    <string>${escape(execPath)}</string>
    <string>${LOGIN_ARGUMENT}</string>
  </array>
  <key>RunAtLoad</key>
  <true/>
  <key>ProcessType</key>
  <string>Interactive</string>
</dict>
</plist>
`;
}

/** The program a LaunchAgent written by `macAgentPlist` runs, or null. */
export function parseMacAgentPlist(text: string): string | null {
  const args = text.match(/<key>ProgramArguments<\/key>\s*<array>\s*<string>([^<]*)<\/string>/);
  if (!args) return null;
  return args[1].replace(/&lt;/g, "<").replace(/&gt;/g, ">").replace(/&amp;/g, "&");
}

export function macAgentPath(home = os.homedir()): string {
  return path.join(home, "Library", "LaunchAgents", `${MAC_AGENT_LABEL}.plist`);
}

function samePath(a: string, b: string, platform: NodeJS.Platform): boolean {
  const normal = (p: string) => path.normalize(p);
  return platform === "linux"
    ? normal(a) === normal(b)
    : normal(a).toLowerCase() === normal(b).toLowerCase();
}

// The program the entry names, or null when there is none.
function registeredProgram(context: LoginItemContext): string | null {
  if (context.platform === "win32") {
    try {
      const output = execFileSync(
        "reg",
        ["query", RUN_KEY, "/v", windowsValueName(context.portable)],
        { encoding: "utf8", stdio: ["ignore", "pipe", "ignore"], windowsHide: true },
      );
      return parseRegQuery(output, windowsValueName(context.portable));
    } catch {
      // reg exits with an error when the value is not there.
      return null;
    }
  }
  try {
    return parseMacAgentPlist(fs.readFileSync(macAgentPath(context.home), "utf8"));
  } catch {
    return null;
  }
}

function unavailableReason(context: LoginItemContext): string | null {
  if (context.platform !== "win32" && context.platform !== "darwin") {
    return "Start at login is available on Windows and macOS.";
  }
  if (context.platform === "darwin" && context.execPath.includes("/AppTranslocation/")) {
    return "Move MyTV to the Applications folder, then open it from there to start it at login.";
  }
  return null;
}

export function loginItemState(context: LoginItemContext): LoginItemState {
  const reason = unavailableReason(context);
  if (reason) return { available: false, on: false, reason };
  const program = registeredProgram(context);
  return {
    available: true,
    on: program !== null && samePath(program, context.execPath, context.platform),
  };
}

/** Turns start at login on or off for this copy. Returns why it could not, or null. */
export function setLoginItem(context: LoginItemContext, on: boolean): string | null {
  const reason = unavailableReason(context);
  if (reason) return reason;
  try {
    if (context.platform === "win32") {
      const name = windowsValueName(context.portable);
      if (on) {
        reg([
          "add",
          RUN_KEY,
          "/v",
          name,
          "/t",
          "REG_SZ",
          "/d",
          windowsRunCommand(context.execPath),
          "/f",
        ]);
        // Absent means enabled, so a value Task Manager left saying "disabled" is removed.
        try {
          reg(["delete", STARTUP_APPROVED_KEY, "/v", name, "/f"]);
        } catch {
          // Usually not there.
        }
      } else if (registeredProgram(context) !== null) {
        reg(["delete", RUN_KEY, "/v", name, "/f"]);
      }
    } else if (on) {
      const file = macAgentPath(context.home);
      fs.mkdirSync(path.dirname(file), { recursive: true });
      fs.writeFileSync(file, macAgentPlist(context.execPath));
    } else {
      fs.rmSync(macAgentPath(context.home), { force: true });
    }
    return null;
  } catch (err: any) {
    return `Could not change start at login: ${err.message}`;
  }
}

/**
 * Points an entry whose program no longer exists at this copy, because the folder or the app was
 * moved. Returns true when it did.
 */
export function repairLoginItem(
  context: LoginItemContext,
  exists: (file: string) => boolean = fs.existsSync,
): boolean {
  if (unavailableReason(context)) return false;
  const program = registeredProgram(context);
  if (program === null || samePath(program, context.execPath, context.platform)) return false;
  if (exists(program)) return false;
  return setLoginItem(context, true) === null;
}

function reg(args: string[]) {
  execFileSync("reg", args, { stdio: "ignore", windowsHide: true });
}
