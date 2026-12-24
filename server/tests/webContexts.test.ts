import assert from "node:assert/strict";
import express from "express";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import test from "node:test";
import { createElement, type ReactNode } from "react";
import { Window } from "happy-dom";
import type { SearchResult } from "../../src/lib/types";

// The web app's LibraryContext and RecsContext, rendered in a stand-in page
// (happy-dom) against the real API, for their optimistic changes: what the
// page shows offline, and what a failed save puts back. Also the dialogs'
// saves, which must send only what the user changed. Requests go to the
// test server unless a test intercepts one to make it fail.

const tempDir = fs.mkdtempSync(path.join(os.tmpdir(), "mytv-web-contexts-"));
process.env.DB_NAME = path.join(tempDir, "test.db");

const page = new Window({ url: "http://localhost" });
const browser = { onLine: true, userAgent: "node" };
for (const key of Object.getOwnPropertyNames(page)) {
  if (key in globalThis) continue;
  Object.defineProperty(globalThis, key, {
    configurable: true,
    get: () => (page as unknown as Record<string, unknown>)[key],
  });
}
// Events the app dispatches on `window` must be the page's own kind.
for (const [key, value] of Object.entries({
  window: page,
  document: page.document,
  navigator: browser,
  Event: page.Event,
  CustomEvent: page.CustomEvent,
  IS_REACT_ACT_ENVIRONMENT: true,
})) {
  Object.defineProperty(globalThis, key, { value, configurable: true, writable: true });
}

type Intercept = (url: URL, init: RequestInit) => Promise<Response> | null;
let intercept: Intercept | null = null;
let baseUrl = "";
const realFetch = globalThis.fetch;
globalThis.fetch = (input: string | URL | Request, init: RequestInit = {}) => {
  const url = new URL(String(input), baseUrl);
  return intercept?.(url, init) ?? realFetch(url, init);
};

const { db } = await import("../db");
const { buildApi } = await import("../api");
const { recommenderId } = await import("../../src/lib/recommenders");
const { api } = await import("../../src/lib/api");
const { readOfflineQueue } = await import("../../src/lib/offlineQueue");
const { ToastProvider } = await import("../../src/lib/ToastContext");
const { AuthProvider, useAuth } = await import("../../src/lib/AuthContext");
const { LibraryProvider, useLibrary } = await import("../../src/lib/LibraryContext");
const { RecsProvider, useRecs } = await import("../../src/lib/RecsContext");
const { matchedShowUpdate } = await import("../../src/lib/titleMatch");
const { default: ArchiveModal } = await import("../../src/components/ArchiveModal");
// A dialog's animations would still be running when the test unmounts it,
// and their cancelling is reported as an unhandled rejection.
const { MotionGlobalConfig } = await import("motion/react");
MotionGlobalConfig.skipAnimations = true;
const { act, cleanup, fireEvent, render, screen, waitFor } = await import("@testing-library/react");

const app = express();
app.use(buildApi());
const server = await new Promise<import("node:http").Server>((resolve) => {
  const listener = app.listen(0, "127.0.0.1", () => resolve(listener));
});
baseUrl = `http://127.0.0.1:${(server.address() as import("node:net").AddressInfo).port}`;

const PROFILE = "profile-contexts";

test.after(async () => {
  cleanup();
  intercept = null;
  // Stops the page's ping, which would keep the process running.
  if (!api.isServerReachable()) await api.recheckServer();
  await queueReleased();
  await new Promise<void>((resolve) => server.close(() => resolve()));
  db.close();
  await page.happyDOM.close();
  fs.rmSync(tempDir, { recursive: true, force: true });
});

test.beforeEach(async () => {
  cleanup();
  intercept = null;
  browser.onLine = true;
  if (!api.isServerReachable()) await api.recheckServer();
  await queueReleased();
  localStorage.clear();
  db.exec(
    "DELETE FROM shows; DELETE FROM sources; DELETE FROM recommendations; DELETE FROM recommenders; DELETE FROM contacts; DELETE FROM profiles; DELETE FROM sync_operations;",
  );
  db.prepare("INSERT INTO profiles (id, name, useHouseholdSources) VALUES (?, 'Pat', 0)").run(
    PROFILE,
  );
  localStorage.setItem("mytv_profile_id", PROFILE);
});

// A replay started by the page itself (the server found again) has ended.
async function queueReleased() {
  for (let i = 0; i < 200 && localStorage.getItem("mytv_sync_queue_claim"); i++) {
    await new Promise((resolve) => setTimeout(resolve, 10));
  }
}

type Library = ReturnType<typeof useLibrary>;
type Recs = ReturnType<typeof useRecs>;

// Renders the app's providers, with [content] inside them, and resolves
// once the profile's lists are loaded. `library()` and `recs()` read the
// latest render.
async function mount(content: ReactNode = null) {
  let profileId: string | undefined;
  let library: Library | null = null;
  let recs: Recs | null = null;
  function Probe() {
    profileId = useAuth().activeProfile?.id;
    library = useLibrary();
    recs = useRecs();
    return content;
  }
  const wrap = (...providers: Array<(props: { children: ReactNode }) => ReactNode>) =>
    providers.reduceRight<ReactNode>(
      (children, provider) => createElement(provider, null, children),
      createElement(Probe),
    );
  render(wrap(ToastProvider, AuthProvider, LibraryProvider, RecsProvider));
  await waitFor(() => {
    assert.equal(profileId, PROFILE);
    assert.ok(library && !library.loading && recs && !recs.loading);
  });
  return { library: () => library!, recs: () => recs! };
}

// The server refuses [method] [path] with its own error, and from then on
// cannot be reached, so the refetch after the refusal reads the page's saved
// copy of each list: what the failed save put back.
function refuseThenDrop(method: string, pathname: string) {
  let refused = false;
  intercept = (url, init) => {
    if (refused) return Promise.reject(new TypeError("Failed to fetch"));
    if (url.pathname !== pathname || init.method !== method) return null;
    refused = true;
    return Promise.resolve(
      new Response(JSON.stringify({ error: "refused" }), {
        status: 500,
        headers: { "Content-Type": "application/json" },
      }),
    );
  };
}

// The refusals are logged by the code under test.
async function quietly<T>(run: () => Promise<T>): Promise<T> {
  const error = console.error;
  console.error = () => {};
  try {
    return await run();
  } finally {
    console.error = error;
  }
}

function insertSource(id: string, name: string) {
  db.prepare("INSERT INTO sources (id, profileId, name, type) VALUES (?, ?, ?, 'streaming')").run(
    id,
    PROFILE,
    name,
  );
}

test("an accept offline lists the show at once, and the replay makes it once", async () => {
  db.prepare(
    "INSERT INTO recommendations (id, profileId, title, mediaType, notes) VALUES ('rec-1', ?, 'Andor', 'tv', 'From Sid')",
  ).run(PROFILE);
  db.prepare("INSERT INTO contacts (id, profileId, name) VALUES ('sid', ?, 'Sid')").run(PROFILE);
  db.prepare(
    "INSERT INTO recommenders (id, profileId, parentKind, parentId, contactId, name, createdAt) VALUES (?, ?, 'recommendation', 'rec-1', 'sid', 'Sid', 1)",
  ).run(recommenderId("recommendation", "rec-1", "sid", "Sid"), PROFILE);
  const { library, recs } = await mount();

  browser.onLine = false;
  let showId: string | null = null;
  await act(async () => {
    showId = await recs().acceptRecommendation("rec-1", null);
  });
  browser.onLine = true;

  assert.ok(showId, "the accept is reported done");
  const listed = library().shows.find((s) => s.id === showId);
  assert.equal(listed?.title, "Andor");
  assert.equal(listed?.comments, "From Sid");
  assert.deepEqual(
    recs().recs.map((r) => r.id),
    [],
  );
  assert.deepEqual(
    recs()
      .recommendersFor("show", showId!)
      .map((row) => row.name),
    ["Sid"],
  );
  assert.equal(readOfflineQueue().length, 1);

  await act(() => api.processSyncQueue());
  assert.deepEqual(db.prepare("SELECT id, title FROM shows WHERE profileId = ?").all(PROFILE), [
    { id: showId, title: "Andor" },
  ]);
  assert.deepEqual(db.prepare("SELECT id FROM recommendations").all(), []);
});

test("Undo of an accept offline takes the show off the page and the server", async () => {
  db.prepare(
    "INSERT INTO recommendations (id, profileId, title, mediaType) VALUES ('rec-2', ?, 'Severance', 'tv')",
  ).run(PROFILE);
  const { library, recs } = await mount();

  browser.onLine = false;
  await act(async () => {
    const showId = await recs().acceptRecommendation("rec-2", null);
    assert.ok(showId);
    // What the Accept toast's Undo deletes it through.
    assert.equal(await library().deleteShow(showId), true);
  });
  browser.onLine = true;

  assert.deepEqual(library().shows, []);
  await act(() => api.processSyncQueue());
  assert.deepEqual(db.prepare("SELECT id FROM shows").all(), []);
});

test("a failed source edit puts back only its own change, not one made meanwhile", async () => {
  insertSource("src-a", "Netflix");
  insertSource("src-b", "Hulu");
  const { library } = await mount();
  const seen = (id: string) => library().sources.find((s) => s.id === id)!;

  refuseThenDrop("PATCH", "/api/sources/src-a");
  await quietly(() =>
    act(async () => {
      const a = library().updateSource(seen("src-a"), { name: "Netflix Basic" });
      const b = library().updateSource(seen("src-b"), { name: "Hulu Live" });
      await Promise.all([a, b]);
    }),
  );

  assert.deepEqual(
    library()
      .sources.map((s) => s.name)
      .sort(),
    ["Hulu Live", "Netflix"],
  );
});

test("a save the server fails says so, after putting the page back", async () => {
  db.prepare(
    "INSERT INTO shows (id, profileId, title, mediaType) VALUES ('show-1', ?, 'Andor', 'tv')",
  ).run(PROFILE);
  insertSource("src-a", "Netflix");
  db.prepare("INSERT INTO contacts (id, profileId, name) VALUES ('sid', ?, 'Sid')").run(PROFILE);
  db.prepare(
    "INSERT INTO recommenders (id, profileId, parentKind, parentId, contactId, name, createdAt) VALUES (?, ?, 'show', 'show-1', NULL, 'Sid', 1)",
  ).run(recommenderId("show", "show-1", null, "Sid"), PROFILE);
  const { library, recs } = await mount();
  const source = library().sources.find((s) => s.id === "src-a")!;
  const unlinked = recs().recommenders.map((row) => row.id);
  // Every save fails on the server; reads still work.
  intercept = (url, init) =>
    !init.method || init.method === "GET"
      ? null
      : Promise.resolve(
          new Response(JSON.stringify({ error: "The server could not complete this request." }), {
            status: 500,
            headers: { "Content-Type": "application/json" },
          }),
        );

  await quietly(() =>
    act(async () => {
      await library().updateShow("show-1", { rating: 2 });
      await library().updateSource(source, { name: "Max" });
      await recs().saveRecommenders("show", "show-1", [{ contactId: null, name: "Lee" }]);
      await recs().relinkRecommenders(unlinked, "sid");
      await library().deleteSource("src-a");
      await library().deleteShow("show-1");
    }),
  );

  for (const message of [
    'Failed to save the change to "Andor".',
    'Failed to save the change to "Netflix".',
    'Failed to save "Recommended by".',
    "Failed to link the names to Sid.",
    'Failed to delete "Netflix".',
    'Failed to delete "Andor".',
  ]) {
    assert.ok(screen.getByText(message), message);
  }
  assert.deepEqual(
    [library().shows.map((s) => s.id), library().sources.map((s) => s.name)],
    [["show-1"], ["Netflix"]],
  );
});

test("a failed show edit puts back only its own fields, not a later click's", async () => {
  db.prepare(
    "INSERT INTO shows (id, profileId, title, mediaType, comments) VALUES ('show-1', ?, 'Andor', 'tv', 'before')",
  ).run(PROFILE);
  const { library } = await mount();

  refuseThenDrop("PATCH", "/api/shows/show-1");
  await quietly(() =>
    act(async () => {
      const first = library().updateShow("show-1", { comments: "after" });
      const second = library().updateShow("show-1", { rating: 2 });
      await Promise.all([first, second]);
    }),
  );

  const show = library().shows.find((s) => s.id === "show-1");
  assert.deepEqual([show?.comments, show?.rating], ["before", 2]);
});

test("an edit of a show or source deleted elsewhere takes it off the page and says so", async () => {
  db.prepare(
    "INSERT INTO shows (id, profileId, title, mediaType) VALUES ('show-1', ?, 'Andor', 'tv')",
  ).run(PROFILE);
  insertSource("src-a", "Netflix");
  const { library } = await mount();
  const source = library().sources.find((s) => s.id === "src-a")!;
  db.exec("DELETE FROM shows; DELETE FROM sources;");

  await act(async () => {
    assert.equal(await library().updateShow("show-1", { rating: 2 }), false);
    await library().updateSource(source, { name: "Max" });
  });

  assert.deepEqual([library().shows, library().sources], [[], []]);
  assert.ok(screen.getByText(/"Andor" was deleted/));
  assert.ok(screen.getByText(/"Netflix" was deleted/));
});

test("a profile the server no longer has is left for the profile list, which says why", async () => {
  let auth: ReturnType<typeof useAuth> | null = null;
  function AuthProbe() {
    auth = useAuth();
    return null;
  }
  for (const takenLocal of [false, true]) {
    cleanup();
    sessionStorage.clear();
    db.prepare("INSERT OR IGNORE INTO profiles (id, name) VALUES (?, 'Pat')").run(PROFILE);
    db.exec("DELETE FROM private_profiles;");
    localStorage.setItem("mytv_profile_id", PROFILE);
    const { library } = await mount(createElement(AuthProbe));
    db.prepare("DELETE FROM profiles WHERE id = ?").run(PROFILE);
    if (takenLocal) {
      db.prepare("INSERT INTO private_profiles (id, name) VALUES (?, 'Pat')").run(PROFILE);
    }

    await act(async () => {
      await quietly(() => library().refetch());
    });

    await waitFor(() => assert.equal(auth!.activeProfile, null));
    assert.equal(localStorage.getItem("mytv_profile_id"), null);
    assert.deepEqual(auth!.profileGoneNotice, { name: "Pat", takenLocal });
    act(() => auth!.dismissProfileGoneNotice());
    assert.equal(auth!.profileGoneNotice, null);
  }
});

test("a review save sends only what changed, keeping text edited on another device", async () => {
  db.prepare(
    "INSERT INTO shows (id, profileId, title, mediaType, comments) VALUES ('show-1', ?, 'Andor', 'tv', 'before')",
  ).run(PROFILE);
  function Review() {
    const show = useLibrary().shows.find((s) => s.id === "show-1");
    return show ? createElement(ArchiveModal, { show, onClose: () => {}, mode: "review" }) : null;
  }
  await mount(createElement(Review));
  // The phone edits the text after this page loaded it.
  db.prepare("UPDATE shows SET comments = 'from the phone' WHERE id = 'show-1'").run();

  fireEvent.click(screen.getByRole("button", { name: /^2 of / }));
  fireEvent.click(screen.getByRole("button", { name: "Save" }));
  await waitFor(() => {
    const row = db.prepare("SELECT rating, comments FROM shows WHERE id = 'show-1'").get();
    assert.deepEqual({ ...(row as object) }, { rating: 2, comments: "from the phone" });
  });
});

test("Find on TMDB matches a show, and its undo leaves a later edit", async () => {
  db.prepare(
    "INSERT INTO shows (id, profileId, title, mediaType, currentSeason, currentEpisode, status, service) VALUES ('show-m', ?, 'fjord', 'tv', 1, 2, 'watching', 'Max')",
  ).run(PROFILE);
  const { library } = await mount();
  const result = {
    tmdbId: 990102,
    mediaType: "tv",
    title: "Fjord Line",
    posterUrl: "https://image.tmdb.org/t/p/w500/fjord.jpg",
    tmdbData: JSON.stringify({
      id: 990102,
      name: "Fjord Line",
      seasons: [{ season_number: 1, episode_count: 4, air_date: "2020-01-01" }],
    }),
  } as unknown as SearchResult;
  const row = () =>
    db
      .prepare(
        "SELECT title, tmdbId, service, currentEpisode, lastAcknowledgedEpisode, rating FROM shows WHERE id = 'show-m'",
      )
      .get();

  let undo = () => {};
  await act(async () => {
    const change = library().updateProgress(
      "show-m",
      matchedShowUpdate(library().shows[0], result),
    );
    undo = change.undo;
    assert.equal(await change.saved, true);
  });
  const kept = { service: "Max", currentEpisode: 2 };
  assert.deepEqual(row(), {
    ...kept,
    title: "Fjord Line",
    tmdbId: 990102,
    lastAcknowledgedEpisode: "S1E4",
    rating: null,
  });

  await act(async () => {
    await library().updateProgress("show-m", { rating: 2 }).saved;
  });
  await act(async () => undo());
  await waitFor(() =>
    assert.deepEqual(row(), {
      ...kept,
      title: "fjord",
      tmdbId: null,
      lastAcknowledgedEpisode: null,
      rating: 2,
    }),
  );
  assert.equal(library().shows[0].tmdbData, null);
});

test("a failed friend delete puts back the friend and their recommender links", async () => {
  db.prepare("INSERT INTO contacts (id, profileId, name) VALUES ('sid', ?, 'Sid')").run(PROFILE);
  db.prepare(
    "INSERT INTO recommendations (id, profileId, title, mediaType) VALUES ('rec-3', ?, 'Andor', 'tv')",
  ).run(PROFILE);
  db.prepare(
    "INSERT INTO recommenders (id, profileId, parentKind, parentId, contactId, name, createdAt) VALUES (?, ?, 'recommendation', 'rec-3', 'sid', 'Sid', 1)",
  ).run(recommenderId("recommendation", "rec-3", "sid", "Sid"), PROFILE);
  const { recs } = await mount();

  refuseThenDrop("DELETE", "/api/contacts/sid");
  // Refused to the caller too, which tells the user.
  await quietly(() =>
    act(async () => {
      await assert.rejects(recs().deleteContact("sid"));
    }),
  );

  assert.deepEqual(
    recs().contacts.map((c) => c.id),
    ["sid"],
  );
  assert.deepEqual(
    recs().recommenders.map((row) => row.contactId),
    ["sid"],
  );
});
