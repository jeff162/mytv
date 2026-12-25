/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// The desktop app's Settings panel: the `.env` settings an end user is likely to change, edited in
// the control window instead of by hand.
//
// - `.env` stays the one place settings live. The panel rewrites only the lines of the settings the
//   user changed and leaves everything else in the file (comments, settings it does not show) alone,
//   so a hand-edited file and the panel can be used together.
// - It writes the `.env` in the data folder. Electron loads that file first without overriding, so
//   its values win over the other files it reads (see `startApp` in main.ts). A variable set in the
//   system environment wins over every file, so the panel shows it but does not offer to change it.
// - A cleared field is written as `KEY=` rather than removed, so a value from one of the other
//   `.env` files cannot come back on the next start. Every setting here treats empty as unset.
// - Some settings are read on every use and apply as soon as they are saved; the rest are read once
//   at startup and need a restart (`live`).
// - The panel has two tabs. TMDB holds the one thing a household has to provide, the key, with what
//   goes with it; Advanced holds settings with working defaults, which most people never open.
// - Travel mode is not here. It is switched on and off as often as the laptop travels, so it is a
//   switch on the window itself and an item in the tray, written to the same file
//   (`setTravelMode` in main.ts).

import fs from "fs";

export type DesktopSetting = {
  key: string;
  label: string;
  help: string;
  kind: "text" | "secret" | "checkbox";
  tab: "tmdb" | "advanced";
  placeholder?: string;
  /** A web page that helps fill the setting in, opened in the default browser. */
  link?: { label: string; url: string };
  /** Read on every use, so a saved value applies without a restart. */
  live: boolean;
  /**
   * A checkbox that is on unless the setting is `false`, saved empty when on so the default
   * applies. Other checkboxes are off unless the setting is `true`.
   */
  defaultOn?: boolean;
  /** Returns an error message, or null when the value is acceptable. Not called for empty values. */
  validate?: (value: string) => string | null;
};

const API_KEY = /^[A-Za-z0-9._-]+$/;

export const DESKTOP_SETTINGS: DesktopSetting[] = [
  {
    key: "TMDB_API_KEY",
    label: "TMDB API key",
    help: "Needed for show search, posters and release dates. Use the API Key from TMDB's API settings.",
    kind: "secret",
    tab: "tmdb",
    // TMDB's key page; when signed out, TMDB asks the user to sign in or sign up first.
    link: {
      label: "Get a free key at themoviedb.org",
      url: "https://www.themoviedb.org/settings/api",
    },
    live: true,
    validate: (v) =>
      API_KEY.test(v) ? null : "A TMDB key has only letters, digits, '.', '-' and '_'.",
  },
  {
    key: "TMDB_WATCH_REGION",
    label: "Watch region",
    help: "Country code used for where-to-watch suggestions.",
    kind: "text",
    tab: "tmdb",
    placeholder: "US",
    live: true,
    validate: (v) =>
      /^[A-Za-z]{2}$/.test(v) ? null : "Use a two-letter country code, such as US or GB.",
  },
  {
    key: "PROVIDE_TMDB_KEY_TO_CLIENTS",
    label: "Share the TMDB key with devices",
    help: "Devices that connect and have no key of their own can copy this one.",
    kind: "checkbox",
    tab: "tmdb",
    live: true,
  },
  {
    key: "MYTV_SERVER_NAME",
    label: "Server name",
    help: "Server's display name.",
    kind: "text",
    tab: "advanced",
    placeholder: "MyTV",
    live: false,
    validate: (v) => (v.length <= 63 ? null : "Use 63 characters or fewer."),
  },
  {
    key: "MDNS_NAME",
    label: "Network name",
    help: "The server is reachable on the home network at http://<name>.local:<port>.",
    kind: "text",
    tab: "advanced",
    placeholder: "mytv",
    live: false,
    validate: (v) =>
      /^[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?$/.test(v)
        ? null
        : "Use letters, digits and '-' (not at the start or end), without .local.",
  },
  {
    key: "PORT",
    label: "Port",
    help: "The port the web app is served on.",
    kind: "text",
    tab: "advanced",
    placeholder: "3000",
    live: false,
    validate: (v) => {
      const n = Number(v);
      return /^\d+$/.test(v) && n >= 1 && n <= 65535 ? null : "Use a number from 1 to 65535.";
    },
  },
  {
    key: "RUN_BUNDLED_CADDY",
    label: "Start Caddy Server",
    help: "Serves MyTV over HTTPS. Disable if a server already exists.",
    kind: "checkbox",
    tab: "advanced",
    live: false,
    defaultOn: true,
  },
];

const SETTING_BY_KEY = new Map(DESKTOP_SETTINGS.map((s) => [s.key, s]));

/** Checks the values the user is saving. Returns an error message per invalid key. */
export function validateSettings(updates: Record<string, string>): Record<string, string> {
  const errors: Record<string, string> = {};
  for (const [key, value] of Object.entries(updates)) {
    const setting = SETTING_BY_KEY.get(key);
    if (!setting) {
      errors[key] = "Not a setting this panel can change.";
      continue;
    }
    if (/[\r\n]/.test(value)) {
      errors[key] = "Use a single line.";
      continue;
    }
    if (setting.kind === "checkbox") {
      if (value !== (setting.defaultOn ? "false" : "true") && value !== "") {
        errors[key] = "Must be on or off.";
      }
      continue;
    }
    if (value === "") continue;
    const error = setting.validate?.(value) ?? null;
    if (error) errors[key] = error;
  }
  return errors;
}

// dotenv reads an unquoted value up to a '#', and trims it, so anything beyond a plain token is quoted.
// Double quotes come first; dotenv only expands '\n' inside them, which a single-line value with no
// backslash-n cannot trip over, and single quotes cover a value that holds a double quote.
function formatValue(value: string): string {
  if (/^[A-Za-z0-9_.:/@+-]*$/.test(value)) return value;
  if (!value.includes('"') && !value.includes("\\n")) return `"${value}"`;
  if (!value.includes("'")) return `'${value}'`;
  throw new Error("A value cannot hold both kinds of quote.");
}

function assignmentPattern(key: string) {
  return new RegExp(`^\\s*(?:export\\s+)?${key}\\s*=`);
}

/**
 * Returns `text` (a `.env` file's contents) with each key in `updates` set to its value. The first
 * line that assigns a key is rewritten and any later ones removed, since dotenv keeps the last;
 * a key with no line is added at the end. Every other line is kept as it was.
 */
export function applyEnvUpdates(text: string, updates: Record<string, string>): string {
  const newline = text.includes("\r\n") ? "\r\n" : "\n";
  const lines = text === "" ? [] : text.replace(/\r?\n$/, "").split(/\r?\n/);
  const written = new Set<string>();
  const out: string[] = [];

  for (const line of lines) {
    const key = Object.keys(updates).find((k) => assignmentPattern(k).test(line));
    if (key === undefined) {
      out.push(line);
    } else if (!written.has(key)) {
      out.push(`${key}=${formatValue(updates[key])}`);
      written.add(key);
    }
  }
  for (const [key, value] of Object.entries(updates)) {
    if (!written.has(key)) out.push(`${key}=${formatValue(value)}`);
  }
  return out.length ? out.join(newline) + newline : "";
}

/**
 * Writes `updates` into the `.env` file at `envPath`, making the file if there is none. Throws when
 * it could not, with the old file as it was: the new one is written beside it and moved into place,
 * so a crash or a full disk partway never leaves half a file.
 *
 * The file holds the TMDB key, so the new one keeps the old one's permissions. A `.tmp` left by an
 * earlier crash is removed first, because `mode` applies only to a file the write creates.
 */
export function saveEnvFile(envPath: string, updates: Record<string, string>): void {
  const existing = fs.existsSync(envPath) ? fs.statSync(envPath) : null;
  const text = existing ? fs.readFileSync(envPath, "utf8") : "";
  const written = `${envPath}.tmp`;
  fs.rmSync(written, { force: true });
  try {
    fs.writeFileSync(written, applyEnvUpdates(text, updates), {
      mode: existing ? existing.mode & 0o777 : 0o666,
    });
    fs.renameSync(written, envPath);
  } catch (err) {
    fs.rmSync(written, { force: true });
    throw err;
  }
}

export type TmdbKeyTest = { result: "ok" | "rejected" | "unreachable"; message: string };

// The base the server calls (TMDB_BASE in server/services/tmdb.ts), repeated rather than imported,
// because importing a server module here would load the server early (see startApp in main.ts).
const TMDB_CONFIGURATION_URL = "https://api.themoviedb.org/3/configuration";

/**
 * Asks TMDB whether it accepts `key` the way the server sends it (`api_key=`), with the cheapest
 * request it has. Only advice for the user: a key that cannot be checked can still be saved.
 */
export async function testTmdbKey(
  key: string,
  fetchImpl: typeof fetch = fetch,
): Promise<TmdbKeyTest> {
  if (!key) return { result: "rejected", message: "Enter a key first." };
  let status: number;
  try {
    const res = await fetchImpl(`${TMDB_CONFIGURATION_URL}?api_key=${encodeURIComponent(key)}`, {
      signal: AbortSignal.timeout(8000),
    });
    status = res.status;
  } catch {
    return {
      result: "unreachable",
      message: "Couldn't reach TMDB. Check the internet connection. The key can still be saved.",
    };
  }
  if (status >= 200 && status < 300) return { result: "ok", message: "TMDB accepted this key." };
  if (status === 401) {
    // TMDB shows two credentials on the same page; the long one starting "eyJ" is the Read Access
    // Token, which MyTV does not send.
    return {
      result: "rejected",
      message: key.startsWith("eyJ")
        ? "That's TMDB's Read Access Token. Use the shorter API Key from the same page."
        : "TMDB rejected this key. Check that all of it was copied.",
    };
  }
  return {
    result: "unreachable",
    message: `TMDB answered with an error (${status}). Try again later. The key can still be saved.`,
  };
}
