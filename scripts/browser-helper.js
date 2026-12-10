/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Opens the web app, as it is in the working tree, in headless Chromium for a one-off script. When to
// do that at all is in docs/agent-profile.md. Keep the scripts themselves out of the repository:
//
//   import { withApp } from "/path/to/mytv/scripts/browser-helper.js";
//   await withApp(async ({ page, card, cards, openTab }) => {
//     await card("Alpha").getByRole("button", { name: "Watched" }).click();
//     console.log(await cards());
//   });
//
// - Print text. For a question about looks, take a cropped shot with locator.screenshot({ path }).
// - Everything lives in a temporary folder that is removed afterwards, on failure too. The server
//   runs from that folder, so it reads no .env (no API keys, no real database), on free ports.
// - The build leaves out the Electron plugin, which rewrites dist-electron whatever the output
//   folder, and the service worker, which would put a cache between the script and the app.
// - Requests to other hosts are blocked, so posters do not load.
// - Flutter is not covered: it draws to a canvas, so use widget tests there.

import { spawn } from "node:child_process";
import fs from "node:fs";
import net from "node:net";
import os from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { chromium } from "playwright-core";
import { build, loadConfigFromFile } from "vite";

// Every API request names the protocol the server speaks (src/lib/protocol.ts).
const PROTOCOL = JSON.parse(
  fs.readFileSync(new URL("../shared/protocol.json", import.meta.url), "utf8"),
);
const PROTOCOL_HEADERS = { [PROTOCOL.header]: String(PROTOCOL.version) };

const REPO = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");

async function freePort() {
  const probe = net.createServer();
  await new Promise((resolve, reject) => {
    probe.once("error", reject);
    probe.listen(0, resolve);
  });
  const { port } = probe.address();
  await new Promise((resolve) => probe.close(resolve));
  return port;
}

async function flatPlugins(plugins) {
  const found = [];
  for (const entry of plugins ?? []) {
    const plugin = await entry;
    if (Array.isArray(plugin)) found.push(...(await flatPlugins(plugin)));
    else if (plugin) found.push(plugin);
  }
  return found;
}

async function buildWebApp(outDir) {
  const loaded = await loadConfigFromFile(
    { command: "build", mode: "production" },
    path.join(REPO, "vite.config.ts"),
    REPO,
  );
  const plugins = (await flatPlugins(loaded.config.plugins)).filter(
    (plugin) => !/electron|pwa/i.test(plugin.name),
  );
  const noServiceWorker = {
    name: "browser-helper-no-service-worker",
    resolveId: (id) => (id === "virtual:pwa-register" ? "\0no-service-worker" : null),
    load: (id) =>
      id === "\0no-service-worker" ? "export const registerSW = () => async () => {};" : null,
  };
  await build({
    ...loaded.config,
    configFile: false,
    root: REPO,
    mode: "production",
    logLevel: "error",
    plugins: [...plugins, noServiceWorker],
    build: { ...loaded.config.build, outDir, emptyOutDir: true },
  });
}

async function startServer(dir) {
  const port = await freePort();
  const env = { ...process.env };
  for (const name of ["AUTHORIZATION_REQUIRED", "MYTV_DEVICE_JOIN_PASSWORD", "ENABLE_BONJOUR"]) {
    delete env[name];
  }
  const log = [];
  const server = spawn(
    process.execPath,
    ["--import", import.meta.resolve("tsx"), path.join(REPO, "server.ts")],
    {
      cwd: dir,
      stdio: ["ignore", "pipe", "pipe"],
      env: {
        ...env,
        NODE_ENV: "production",
        APP_ROOT_PATH: dir,
        DB_NAME: path.join(dir, "test.db"),
        CACHE_DIR: path.join(dir, "cache"),
        PORT: String(port),
        FLUTTER_WEB_PORT: String(await freePort()),
        MYTV_FLUTTER_WEB_DIR: path.join(dir, "no-flutter-web"),
        MDNS_NAME: `mytv-browser-helper-${process.pid}`,
        MYTV_SERVER_NAME: "MyTV browser helper",
        TMDB_API_KEY: "",
        GEMINI_API_KEY: "",
      },
    },
  );
  server.stdout.on("data", (chunk) => log.push(chunk));
  server.stderr.on("data", (chunk) => log.push(chunk));
  const url = `http://localhost:${port}`;
  for (let attempt = 0; attempt < 120; attempt++) {
    if (server.exitCode !== null) break;
    try {
      if ((await fetch(`${url}/api/profiles`, { headers: PROTOCOL_HEADERS })).ok) {
        return { server, url };
      }
    } catch {
      // Not listening yet.
    }
    await new Promise((resolve) => setTimeout(resolve, 250));
  }
  await stopServer(server);
  throw new Error(`The server did not start:\n${log.join("")}`);
}

async function stopServer(server) {
  if (server.exitCode !== null || server.signalCode !== null) return;
  const exited = new Promise((resolve) => server.once("exit", resolve));
  const force = setTimeout(() => server.kill("SIGKILL"), 5000);
  server.kill("SIGTERM");
  await exited;
  clearTimeout(force);
}

// One season of three aired episodes.
const THREE_EPISODES = {
  last_episode_to_air: { season_number: 1, episode_number: 3, air_date: "2020-01-03" },
  seasons: [{ season_number: 1, episode_count: 3, air_date: "2020-01-01" }],
};

// One title for each place the pages list them.
export const SAMPLE = {
  sources: [
    { name: "Netflix", type: "streaming", isActive: 1 },
    { name: "Hulu", type: "streaming", isActive: 0 },
  ],
  shows: [
    { title: "Alpha", currentEpisode: 1 },
    { title: "Bravo", currentEpisode: 1 },
    { title: "Charlie", currentEpisode: 1 },
    // New Releases takes an archived show with exactly one unwatched episode.
    { title: "New One", status: "completed", isArchived: 1, currentEpisode: 2 },
    { title: "New Two", status: "completed", isArchived: 1, currentEpisode: 2 },
    { title: "Caught Up Show", currentEpisode: 3 },
    { title: "Wanted Show", status: "want-to-watch" },
    { title: "Paused Show", service: "Hulu", currentEpisode: 1 },
    { title: "Finished Show", status: "completed", isArchived: 1, currentEpisode: 3 },
    {
      title: "Streaming Movie",
      status: "want-to-watch",
      mediaType: "movie",
      tmdbData: { watch_providers: { flatrate: [{ provider_name: "Netflix" }] } },
    },
  ],
};

async function seed(url, { sources, shows }) {
  const post = async (route, body, profileId) => {
    const response = await fetch(url + route, {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        ...PROTOCOL_HEADERS,
        ...(profileId ? { "x-profile-id": profileId } : {}),
      },
      body: JSON.stringify(body),
    });
    if (!response.ok) throw new Error(`${route}: ${response.status} ${await response.text()}`);
    return response.json();
  };
  const profile = await post("/api/profiles", { name: "Test" });
  for (const source of sources) await post("/api/sources", source, profile.id);
  for (const show of shows) {
    const row = {
      service: "Netflix",
      status: "watching",
      currentSeason: 1,
      currentEpisode: 0,
      lastAiredDate: show.mediaType === "movie" ? null : "2020-01-03",
      tmdbData: THREE_EPISODES,
      ...show,
    };
    await post("/api/shows", row, profile.id);
  }
  return profile.id;
}

/**
 * Runs `script` against the app, signed in to a profile holding `data`.
 * `page` is the Playwright page; `card(title)` is a title's card, `cards()`
 * each listed card's text on one line, and `openTab(name)` opens a page from
 * the bottom navigation (Home, Library, Recs, Settings).
 */
export async function withApp(
  script,
  { data = SAMPLE, viewport = { width: 420, height: 900 }, colorScheme = "light" } = {},
) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "mytv-browser-"));
  let server;
  let browser;
  try {
    await buildWebApp(path.join(dir, "dist"));
    const started = await startServer(dir);
    server = started.server;
    const { url } = started;
    const profileId = await seed(url, data);
    browser = await chromium.launch();
    const page = await browser.newPage({ viewport, colorScheme });
    page.setDefaultTimeout(5000);
    page.on("pageerror", (error) => console.error(`Page error: ${error.message}`));
    await page.route(
      (target) => target.origin !== url,
      (route) => route.abort(),
    );
    await page.addInitScript((id) => {
      localStorage.setItem("mytv_profile_id", id);
      // Keeps the daily refresh from running mid-script.
      localStorage.setItem(`mytv_last_refresh_${id}`, new Date().toLocaleDateString("en-CA"));
    }, profileId);
    await page.goto(url);
    const heading = page.locator("h3");
    await page.getByRole("tab", { name: "Available" }).waitFor();
    const cardOf = (titles) =>
      titles.locator(
        "xpath=ancestor::div[contains(@class,'rounded-2xl') or contains(@class,'rounded-3xl')][1]",
      );
    await script({
      page,
      url,
      profileId,
      card: (title) => cardOf(heading.filter({ hasText: new RegExp(`^${RegExp.escape(title)}$`) })),
      cards: async () =>
        (await cardOf(heading).allInnerTexts()).map((text) => text.split(/\s*\n\s*/).join(" | ")),
      openTab: (name) => page.locator("nav").getByRole("button", { name }).click(),
    });
  } finally {
    await browser?.close();
    if (server) await stopServer(server);
    fs.rmSync(dir, { recursive: true, force: true });
  }
}
