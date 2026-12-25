import assert from "node:assert/strict";
import express from "express";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import test from "node:test";

// The web app's offline queue (src/lib/offlineQueue.ts) replayed by its own
// client code (processSyncQueue in src/lib/api.ts) against the real API. The
// browser globals it needs are stood in for, and `fetch` goes to the test
// server unless a test intercepts a request to make it fail.

const tempDir = fs.mkdtempSync(path.join(os.tmpdir(), "mytv-offline-queue-"));
process.env.DB_NAME = path.join(tempDir, "test.db");

class MemoryStorage {
  private items = new Map<string, string>();
  get length() {
    return this.items.size;
  }
  key(index: number) {
    return [...this.items.keys()][index] ?? null;
  }
  getItem(key: string) {
    return this.items.get(key) ?? null;
  }
  setItem(key: string, value: string) {
    this.items.set(key, String(value));
  }
  removeItem(key: string) {
    this.items.delete(key);
  }
  clear() {
    this.items.clear();
  }
}

const browser = { onLine: true };
const page = Object.assign(new EventTarget(), { location: { origin: "http://localhost" } });
Object.assign(globalThis, { localStorage: new MemoryStorage(), window: page });
Object.defineProperty(globalThis, "navigator", { value: browser, configurable: true });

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
const { raiseSyncGeneration } = await import("../services/syncGenerations");
const { api, PROFILE_GONE_EVENT, ServerSlowError } = await import("../../src/lib/api");
const { API_PROTOCOL_HEADER, API_PROTOCOL_VERSION } = await import("../../src/lib/protocol");
const { claimQueue, queuedRequestProtocol, readOfflineQueue, releaseQueue, upgradeQueuedRequest } =
  await import("../../src/lib/offlineQueue");

const app = express();
app.use(buildApi());
const server = await new Promise<import("node:http").Server>((resolve) => {
  const listener = app.listen(0, "127.0.0.1", () => resolve(listener));
});
baseUrl = `http://127.0.0.1:${(server.address() as import("node:net").AddressInfo).port}`;

const PROFILE = "profile-queue";

test.after(async () => {
  // Stops the page's ping, which would keep the process running.
  intercept = null;
  if (!api.isServerReachable() || api.protocolRefusal()) await api.recheckServer();
  await queueReleased();
  await new Promise<void>((resolve) => server.close(() => resolve()));
  db.close();
  fs.rmSync(tempDir, { recursive: true, force: true });
});

test.beforeEach(async () => {
  intercept = null;
  browser.onLine = true;
  // A test that left the server unreachable stops the page's ping.
  if (!api.isServerReachable() || api.protocolRefusal()) await api.recheckServer();
  await queueReleased();
  localStorage.clear();
  db.exec(
    "DELETE FROM shows; DELETE FROM profiles; DELETE FROM contacts; DELETE FROM sync_operations; DELETE FROM sync_field_edits; DELETE FROM sync_generations; DELETE FROM episode_marks;",
  );
  db.prepare("INSERT INTO profiles (id, name) VALUES (?, 'Queue')").run(PROFILE);
  localStorage.setItem("mytv_profile_id", PROFILE);
});

// Writes made while the browser is offline are queued, not sent.
async function offline<T>(write: () => Promise<T>): Promise<T> {
  browser.onLine = false;
  try {
    return await write();
  } finally {
    browser.onLine = true;
  }
}

// Replays the queue and resolves what `offline-sync-complete` reported, or
// null when nothing was answered.
async function replay(): Promise<Record<string, number> | null> {
  let refused: Record<string, number> | null = null;
  const listener = (event: Event) => {
    refused = (event as CustomEvent).detail.refused;
  };
  window.addEventListener("offline-sync-complete", listener);
  try {
    await api.processSyncQueue();
  } finally {
    window.removeEventListener("offline-sync-complete", listener);
  }
  return refused;
}

// A replay started by the page itself (reachability returning) has ended.
async function queueReleased() {
  for (let i = 0; i < 200 && localStorage.getItem("mytv_sync_queue_claim"); i++) {
    await new Promise((resolve) => setTimeout(resolve, 10));
  }
}

async function addShow(title: string) {
  const show = await api.addShow({
    title,
    service: "Netflix",
    mediaType: "tv",
    tmdbId: null,
    currentSeason: 1,
    currentEpisode: 1,
    status: "watching",
  } as Parameters<typeof api.addShow>[0]);
  return show.id;
}

function showRow(id: string) {
  return db.prepare("SELECT * FROM shows WHERE id = ?").get(id) as Record<string, unknown>;
}

function urls(): string[] {
  return readOfflineQueue().map((item) => `${item.options.method} ${item.url}`);
}

test("a queued request stays queued until the server has answered it", async () => {
  await offline(async () => {
    await addShow("One");
    await addShow("Two");
    await addShow("Three");
  });
  assert.equal(readOfflineQueue().length, 3);

  let sends = 0;
  intercept = (url, init) => {
    if (url.pathname !== "/api/shows" || init.method !== "POST") return null;
    sends += 1;
    if (sends === 1) return null;
    // A tab closed now loses nothing: the second is still queued, and
    // only the first, which the server answered, is gone.
    assert.equal(readOfflineQueue().length, 2);
    return Promise.reject(new TypeError("Failed to fetch"));
  };
  assert.deepEqual(await replay(), {}, "the first was answered");
  assert.deepEqual(
    readOfflineQueue().map((item) => JSON.parse(item.options.body!).title),
    ["Two", "Three"],
  );
  assert.equal(api.isServerReachable(), false);

  intercept = null;
  await api.recheckServer();
  await queueReleased();
  assert.equal(readOfflineQueue().length, 0);
  const titles = db.prepare("SELECT title FROM shows ORDER BY title").all() as Array<{
    title: string;
  }>;
  assert.deepEqual(
    titles.map((row) => row.title),
    ["One", "Three", "Two"],
  );
});

test("a refusal is dropped and reported, and an answer not from MyTV keeps the request", async () => {
  const stale = await addShow("Stale");
  const later = await addShow("Later");
  // Another device moves the first show on.
  db.prepare("UPDATE shows SET currentEpisode = 6, progressVersion = 2 WHERE id = ?").run(stale);

  await offline(async () => {
    await api.updateShow(stale, { currentSeason: 1, currentEpisode: 3 }, 1);
    await api.updateShow(later, { comments: "queued" });
  });

  intercept = (url) =>
    url.pathname === `/api/shows/${later}`
      ? Promise.resolve(new Response("<html>502 Bad Gateway</html>", { status: 502 }))
      : null;
  assert.deepEqual(await replay(), { stale: 1 });
  assert.equal(showRow(stale).currentEpisode, 6);
  assert.deepEqual(urls(), [`PATCH /api/shows/${later}`]);
  assert.equal(api.isServerReachable(), false);
});

test("a failure the server says may pass is sent again, and any other is dropped", async (t) => {
  const busy = await addShow("Busy");
  const broken = await addShow("Broken");
  await offline(async () => {
    await api.updateShow(busy, { comments: "kept" });
    await api.updateShow(broken, { comments: "dropped" });
  });
  t.mock.timers.enable({ apis: ["setTimeout"] });
  let refused: Record<string, number> | null = null;
  const listener = (event: Event) => {
    refused = (event as CustomEvent).detail.refused;
  };
  window.addEventListener("offline-sync-complete", listener);

  // Another connection holds the write lock, so the server's write fails as
  // it would on a locked file: the request stays first, and nothing is
  // reported.
  const { default: Database } = await import("better-sqlite3");
  const other = new Database(process.env.DB_NAME!);
  db.pragma("busy_timeout = 0");
  try {
    other.exec("BEGIN IMMEDIATE");
    await api.processSyncQueue();
    assert.equal(refused, null);
    assert.deepEqual(urls(), [`PATCH /api/shows/${busy}`, `PATCH /api/shows/${broken}`]);
    assert.equal(api.isServerReachable(), true);
    other.exec("ROLLBACK");

    // A failure of any other kind would only repeat, so it is dropped and
    // reported rather than holding up what is queued behind it.
    intercept = (url) =>
      url.pathname === `/api/shows/${broken}`
        ? Promise.resolve(Response.json({ error: "failed", retry: false }, { status: 500 }))
        : null;
    for (let i = 0; i < 50 && readOfflineQueue().length > 0; i++) {
      await realFetch(`${baseUrl}/api/config`);
      t.mock.timers.tick(1000);
    }
    await queueReleased();
  } finally {
    window.removeEventListener("offline-sync-complete", listener);
    other.close();
    db.pragma("busy_timeout = 5000");
  }
  assert.deepEqual(refused, { refused: 1 });
  assert.equal(readOfflineQueue().length, 0);
  assert.equal(showRow(busy).comments, "kept");
  assert.equal(showRow(broken).comments, null);
});

test("saves the server keeps failing on are shown as waiting until it takes them", async (t) => {
  const id = await addShow("Waiting");
  await offline(() => api.updateShow(id, { comments: "kept" }));
  t.mock.timers.enable({ apis: ["setTimeout"] });
  let now = 0;
  t.mock.method(performance, "now", () => now);
  const seen: boolean[] = [];
  const listener = () => seen.push(api.savesWaiting());
  window.addEventListener("saves-waiting", listener);
  try {
    intercept = (_url, init) =>
      init.method === "PATCH"
        ? Promise.resolve(Response.json({ error: "disk full", retry: true }, { status: 500 }))
        : null;
    await api.processSyncQueue();
    assert.equal(api.savesWaiting(), false, "a first failure may pass");
    now = 60_000;
    await api.processSyncQueue();
    assert.equal(api.savesWaiting(), true);
    assert.equal(api.isServerReachable(), true);

    intercept = null;
    await api.processSyncQueue();
    assert.deepEqual(seen, [true, false]);
    assert.equal(showRow(id).comments, "kept");
    // Lets the retry the failures scheduled run, or it would stay pending
    // for the tests after this one once the mocked timers are gone.
    for (let i = 0; i < 10; i++) {
      await realFetch(`${baseUrl}/api/config`);
      t.mock.timers.tick(1000);
    }
  } finally {
    window.removeEventListener("saves-waiting", listener);
  }
});

test("the profile list answers from its saved copy when the server fails", async () => {
  const failing: Intercept = (url) =>
    url.pathname === "/api/profiles"
      ? Promise.resolve(Response.json({ error: "failed" }, { status: 500 }))
      : null;
  intercept = failing;
  await assert.rejects(api.getProfiles(), "nothing is saved yet");
  intercept = null;
  const profiles = await api.getProfiles();
  assert.equal(profiles.length, 1);
  intercept = failing;
  assert.deepEqual(await api.getProfiles(), profiles);
});

test("a request applied but not answered is harmless sent again", async () => {
  const watched = await addShow("Watched");
  await offline(async () => {
    await addShow("Added");
    await api.updateShow(watched, { currentSeason: 1, currentEpisode: 2 }, 1);
  });
  // A request reaches the server, but its answer is lost.
  const answerLost = (url: URL, init: RequestInit) =>
    realFetch(url, init).then((): Response => {
      throw new TypeError("Failed to fetch");
    });

  intercept = (url, init) => (init.method === "POST" ? answerLost(url, init) : null);
  assert.equal(await replay(), null);
  assert.equal(readOfflineQueue().length, 2, "both are still queued");

  // Sent again, the create succeeds; the progress edit is applied and its
  // answer lost in turn.
  intercept = (url, init) => (init.method === "PATCH" ? answerLost(url, init) : null);
  assert.deepEqual(await replay(), {});
  assert.deepEqual(urls(), [`PATCH /api/shows/${watched}`]);

  // Sent again, the server holds the position already, so nothing is refused.
  intercept = null;
  assert.deepEqual(await replay(), {});
  assert.equal(readOfflineQueue().length, 0);
  assert.equal(
    (db.prepare("SELECT COUNT(*) AS n FROM shows WHERE title = 'Added'").get() as { n: number }).n,
    1,
  );
  assert.equal(showRow(watched).currentEpisode, 2);
  assert.equal(showRow(watched).progressVersion, 2);
});

// A request that gets no answer until its time limit aborts it.
const unanswered = (init: RequestInit) =>
  new Promise<Response>((_, reject) => {
    const signal = init.signal!;
    const abort = () => reject(signal.reason);
    if (signal.aborted) abort();
    else signal.addEventListener("abort", abort);
  });

async function until(condition: () => boolean, what: string) {
  for (let i = 0; i < 2000 && !condition(); i++) {
    await new Promise((resolve) => setImmediate(resolve));
  }
  assert.ok(condition(), what);
}

test("an edit the server is slow to answer is sent again without going offline", async (t) => {
  const id = await addShow("Slow");
  t.mock.timers.enable({ apis: ["setTimeout"] });
  let sends = 0;
  let applied = false;
  intercept = (url, init) => {
    if (init.method !== "PATCH") return null;
    sends += 1;
    if (sends === 1) {
      // Applied, with its answer too late.
      void realFetch(url, { ...init, signal: undefined }).then(() => (applied = true));
      return unanswered(init);
    }
    return sends === 2 ? unanswered(init) : null;
  };

  const edit = api.updateShow(id, { currentSeason: 1, currentEpisode: 2 }, 1);
  await until(() => applied, "the first send arrived");
  t.mock.timers.tick(5000);
  assert.equal(((await edit) as { offline?: boolean }).offline, true);

  // The resend is slow too, so it waits in the queue and goes again later.
  await until(() => sends === 2, "sent again at once");
  t.mock.timers.tick(6000);
  await until(() => !localStorage.getItem("mytv_sync_queue_claim"), "the replay stopped");
  assert.equal(readOfflineQueue().length, 1);
  for (let i = 0; i < 50 && sends < 3; i++) {
    await realFetch(`${baseUrl}/api/config`);
    t.mock.timers.tick(1000);
  }
  await until(() => readOfflineQueue().length === 0, "sent in the end");
  assert.equal(api.isServerReachable(), true);
  assert.equal(showRow(id).currentEpisode, 2);
  assert.equal(showRow(id).progressVersion, 2, "applied once");
});

test("the server counts as offline after two slow checks, not one", async (t) => {
  t.mock.timers.enable({ apis: ["setTimeout"] });
  let pings = 0;
  let slowPings = 1;
  intercept = (url, init) => {
    if (init.method !== "HEAD") return null;
    pings += 1;
    return pings <= slowPings ? unanswered(init) : null;
  };
  const once = api.recheckServer();
  t.mock.timers.tick(2000);
  assert.equal(await once, true);
  assert.equal(pings, 2);

  pings = 0;
  slowPings = 2;
  const twice = api.recheckServer();
  t.mock.timers.tick(2000);
  await until(() => pings === 2, "asked again");
  t.mock.timers.tick(2000);
  assert.equal(await twice, false);
  assert.equal(api.isServerReachable(), false);
});

test("a slow read with no saved copy, or a slow online-only request, says so", async (t) => {
  t.mock.timers.enable({ apis: ["setTimeout"] });
  let slow = false;
  intercept = (_url, init) => (slow && init.method !== "HEAD" ? unanswered(init) : null);
  const timeOut = async (request: Promise<unknown>) => {
    t.mock.timers.tick(20_000);
    return request;
  };

  slow = true;
  await assert.rejects(timeOut(api.getShows()), ServerSlowError);
  await assert.rejects(timeOut(api.searchSuggestions("slow")), ServerSlowError);
  slow = false;
  assert.deepEqual(await api.getShows(), []);
  slow = true;
  assert.deepEqual(await timeOut(api.getShows()), [], "the saved copy answers");
  assert.equal(api.isServerReachable(), true);
});

test("a live edit made elsewhere after the queued one wins its field", async () => {
  const id = await addShow("Elsewhere");
  await offline(() => api.updateShow(id, { comments: "offline", rating: 2 }));
  await new Promise((resolve) => setTimeout(resolve, 5));
  const live = await realFetch(`${baseUrl}/api/shows/${id}`, {
    method: "PATCH",
    headers: {
      "content-type": "application/json",
      "x-profile-id": PROFILE,
      [API_PROTOCOL_HEADER]: String(API_PROTOCOL_VERSION),
    },
    body: JSON.stringify({ comments: "newer" }),
  });
  assert.equal(live.status, 200);

  assert.deepEqual(await replay(), {});
  const row = showRow(id);
  assert.equal(row.comments, "newer");
  assert.equal(row.rating, 2);
});

test("a change queued before the profile was restored is refused and reported", async () => {
  const id = await addShow("Restored");
  await api.getShows();
  await offline(() => api.updateShow(id, { comments: "before the restore" }));
  raiseSyncGeneration(PROFILE);

  assert.deepEqual(await replay(), { restored: 1 });
  assert.equal(showRow(id).comments, null);
  assert.equal(readOfflineQueue().length, 0);

  // Made after the page learned the new generation, it goes through.
  await api.getShows();
  await offline(() => api.updateShow(id, { comments: "after" }));
  assert.deepEqual(await replay(), {});
  assert.equal(showRow(id).comments, "after");
});

test("a change queued for a profile the server no longer has is refused, and the page told", async () => {
  const id = await addShow("Gone");
  await api.getShows();
  await offline(() => api.updateShow(id, { comments: "offline" }));
  // Its restore generation is no longer the one the change was made under,
  // which must not hide that the profile itself is gone.
  raiseSyncGeneration(PROFILE);
  db.prepare("DELETE FROM profiles WHERE id = ?").run(PROFILE);
  const gone: unknown[] = [];
  const listener = (event: Event) => gone.push((event as CustomEvent).detail);
  window.addEventListener(PROFILE_GONE_EVENT, listener);
  try {
    assert.deepEqual(await replay(), { profileGone: 1 });
  } finally {
    window.removeEventListener(PROFILE_GONE_EVENT, listener);
  }
  assert.deepEqual(gone, [{ profileId: PROFILE, takenLocal: false }]);
  assert.equal(showRow(id).comments, null);
  assert.equal(readOfflineQueue().length, 0);
});

test("an edit of a row deleted meanwhile is reported, on every route that edits one", async () => {
  const id = await addShow("Deleted");
  await offline(async () => {
    await api.updateShow(id, { comments: "offline" });
    await api.updateSource("gone", { name: "Max" }, { details: 1 });
    await api.updateContact("gone", { name: "Lee" });
    await api.updateRecommendation("gone", { title: "Soon" });
  });
  db.prepare("DELETE FROM shows WHERE id = ?").run(id);

  assert.deepEqual(await replay(), { deleted: 4 });
  assert.equal(readOfflineQueue().length, 0);
});

test("a queued request that can't be read is kept aside, not written over", async () => {
  const id = await addShow("Kept");
  await offline(() => api.updateShow(id, { comments: "first" }));
  const broken = { url: 42 };
  const queue = JSON.parse(localStorage.getItem("mytv_sync_queue")!);
  localStorage.setItem("mytv_sync_queue", JSON.stringify([queue[0], broken]));

  await offline(() => api.updateShow(id, { comments: "second" }));

  assert.deepEqual(urls(), [`PATCH /api/shows/${id}`, `PATCH /api/shows/${id}`]);
  assert.deepEqual(JSON.parse(localStorage.getItem("mytv_sync_queue_unreadable")!), [
    JSON.stringify(broken),
  ]);
});

test("a request kept aside and read again is kept once", () => {
  const broken = JSON.stringify([{ url: 42 }]);
  // Its queue not rewritten after the first read: the write failed, or
  // another tab read it at the same moment.
  localStorage.setItem("mytv_sync_queue", broken);
  readOfflineQueue();
  localStorage.setItem("mytv_sync_queue", broken);
  readOfflineQueue();

  assert.deepEqual(JSON.parse(localStorage.getItem("mytv_sync_queue_unreadable")!), [
    JSON.stringify({ url: 42 }),
  ]);
});

test("a queue that can't be read at all is kept aside, not replaced", async () => {
  const id = await addShow("Kept");
  localStorage.setItem("mytv_sync_queue", "not a queue");

  await offline(() => api.updateShow(id, { comments: "queued" }));

  assert.deepEqual(urls(), [`PATCH /api/shows/${id}`]);
  assert.deepEqual(JSON.parse(localStorage.getItem("mytv_sync_queue_unreadable")!), [
    "not a queue",
  ]);
});

test("while anything is queued, a new write waits behind it", async () => {
  const id = await addShow("Ordered");
  await offline(() => api.updateShow(id, { comments: "first" }));

  const sent: string[] = [];
  intercept = (url, init) => {
    if (init.method === "PATCH") sent.push(JSON.parse(String(init.body)).comments);
    return null;
  };
  const result = await api.updateShow(id, { comments: "second" });
  assert.equal((result as { offline?: boolean }).offline, true);
  await queueReleased();
  assert.deepEqual(sent, ["first", "second"]);
  assert.equal(showRow(id).comments, "second");
});

test("a request no conversion can bring to the server's protocol is dropped and reported", async () => {
  const id = await addShow("Protocol");
  await offline(async () => {
    await api.updateShow(id, { comments: "old" });
    await api.updateShow(id, { comments: "older side" });
  });

  let first = true;
  intercept = (url, init) => {
    if (init.method !== "PATCH") return null;
    const update = first ? "client" : "server";
    first = false;
    return Promise.resolve(
      Response.json(
        {
          error: "protocol",
          protocolMismatch: true,
          update,
          protocol: update === "client" ? API_PROTOCOL_VERSION : API_PROTOCOL_VERSION - 1,
        },
        { status: 409 },
      ),
    );
  };
  // The first was written under an older protocol than both sides speak;
  // the second needs the server updated, so it waits.
  assert.deepEqual(await replay(), { outdated: 1 });
  assert.equal(readOfflineQueue().length, 1);
  assert.equal(api.protocolRefusal(), "server");
});

test("a tab doesn't replay while another holds the queue", async () => {
  const id = await addShow("Claimed");
  await offline(() => api.updateShow(id, { comments: "queued" }));
  localStorage.setItem(
    "mytv_sync_queue_claim",
    JSON.stringify({ tab: "another-tab", until: Date.now() + 60_000 }),
  );
  assert.equal(await replay(), null);
  assert.equal(readOfflineQueue().length, 1);

  // A claim that has run out, from a tab closed mid-replay, holds nothing.
  localStorage.setItem(
    "mytv_sync_queue_claim",
    JSON.stringify({ tab: "another-tab", until: Date.now() - 1 }),
  );
  assert.deepEqual(await replay(), {});
  assert.equal(showRow(id).comments, "queued");
  assert.equal(claimQueue(1000), true);
  releaseQueue();
});

test("the same create sent again changes nothing, on every create route", async () => {
  const headers = {
    "content-type": "application/json",
    "x-profile-id": PROFILE,
    [API_PROTOCOL_HEADER]: String(API_PROTOCOL_VERSION),
  };
  const creates: Array<[string, Record<string, unknown>]> = [
    ["/api/shows", { id: "show-twice", title: "Twice", mediaType: "tv", status: "watching" }],
    ["/api/recommendations", { id: "rec-twice", title: "Twice", mediaType: "tv" }],
    ["/api/contacts", { id: "contact-twice", name: "Twice" }],
    ["/api/sources", { id: "source-twice", name: "Twice", type: "streaming" }],
    ["/api/profiles", { id: "profile-twice", name: "Twice" }],
  ];
  for (const [route, body] of creates) {
    for (const attempt of [1, 2]) {
      const response = await realFetch(`${baseUrl}${route}`, {
        method: "POST",
        headers,
        body: JSON.stringify(body),
      });
      assert.equal(response.status, 200, `${route} attempt ${attempt}`);
      assert.equal(((await response.json()) as { id: string }).id, body.id, route);
    }
  }
});

test("a replayed edit loses to a newer edit of the field, on every edit route", async () => {
  const headers = (editedAt?: number) => ({
    "content-type": "application/json",
    "x-profile-id": PROFILE,
    [API_PROTOCOL_HEADER]: String(API_PROTOCOL_VERSION),
    ...(editedAt ? { "x-mytv-edited-at": String(editedAt) } : {}),
  });
  const send = (method: string, route: string, body: object, editedAt?: number) =>
    realFetch(`${baseUrl}${route}`, {
      method,
      headers: headers(editedAt),
      body: JSON.stringify(body),
    }).then((response) => {
      assert.equal(response.ok, true, `${method} ${route}: ${response.status}`);
    });

  await send("POST", "/api/contacts", { id: "contact-edit", name: "Friend" });
  const edits: Array<[string, string, object, () => unknown]> = [
    [
      "/api/contacts/contact-edit",
      "name",
      { name: "Old" },
      () => db.prepare("SELECT name FROM contacts WHERE id = 'contact-edit'").get(),
    ],
    [
      `/api/profiles/${PROFILE}`,
      "name",
      { name: "Old" },
      () => db.prepare("SELECT name FROM profiles WHERE id = ?").get(PROFILE),
    ],
  ];
  const madeOffline = Date.now() - 60_000;
  for (const [route, field, stale, read] of edits) {
    await send("PATCH", route, { [field]: "Newer" });
    await send("PATCH", route, stale, madeOffline);
    assert.deepEqual(read(), { [field]: "Newer" }, route);
  }
});

// The protocol each request was written under, and the conversion of queued
// requests one version at a time. These use stand-in steps, since protocol 1
// has none yet.

type Item = Parameters<typeof upgradeQueuedRequest>[0];

function queued(protocol: string | null, body: object = { name: "Old" }): Item {
  const headers: Record<string, string> = { "x-profile-id": "p1" };
  if (protocol !== null) headers[API_PROTOCOL_HEADER] = protocol;
  return {
    id: "op-1",
    url: "/api/shows/s1",
    options: { method: "PUT", headers, body: JSON.stringify(body) },
    timestamp: 1,
  };
}

const renameField = (item: Item): Item => {
  const { name, ...rest } = JSON.parse(item.options.body!);
  return { ...item, options: { ...item.options, body: JSON.stringify({ ...rest, title: name }) } };
};

test("a queued request keeps the protocol it was written under", () => {
  assert.equal(queuedRequestProtocol(queued(String(API_PROTOCOL_VERSION))), API_PROTOCOL_VERSION);
  assert.equal(queuedRequestProtocol(queued("3")), 3);
});

test("one queued before the protocol existed is in protocol 1's shapes", () => {
  assert.equal(queuedRequestProtocol(queued(null)), 1);
  assert.equal(queuedRequestProtocol(queued("garbage")), 1);
});

test("a request already at this build's protocol is left alone", () => {
  const item = queued(String(API_PROTOCOL_VERSION));
  assert.deepEqual(upgradeQueuedRequest(item), item);
});

test("each step converts the request and moves its header on", () => {
  const upgraded = upgradeQueuedRequest(queued("1"), { 1: renameField, 2: (item) => item }, 3)!;
  assert.equal(upgraded.options.headers![API_PROTOCOL_HEADER], "3");
  assert.equal(upgraded.options.headers!["x-profile-id"], "p1");
  assert.deepEqual(JSON.parse(upgraded.options.body!), { title: "Old" });
});

test("without a step the request stays at the version it reached", () => {
  const upgraded = upgradeQueuedRequest(queued("1"), { 1: renameField }, 3)!;
  assert.equal(queuedRequestProtocol(upgraded), 2);
  assert.deepEqual(JSON.parse(upgraded.options.body!), { title: "Old" });
});

test("a request queued before the account went stops naming it, and a settings change is dropped", () => {
  const item = queued("2");
  item.options.headers!["x-account-id"] = "local";
  const upgraded = upgradeQueuedRequest(item)!;
  assert.equal(queuedRequestProtocol(upgraded), API_PROTOCOL_VERSION);
  assert.equal(upgraded.options.headers!["x-account-id"], undefined);
  assert.equal(upgradeQueuedRequest({ ...queued("2"), url: "/api/account-settings" }), null);
});

test("a refresh queued before titles synced on their own is dropped", () => {
  assert.equal(upgradeQueuedRequest({ ...queued("3"), url: "/api/shows/refresh" }), null);
  assert.equal(queuedRequestProtocol(upgradeQueuedRequest(queued("3"))!), API_PROTOCOL_VERSION);
});

test("a step can drop a request the new protocol has no counterpart for", () => {
  assert.equal(upgradeQueuedRequest(queued("1"), { 1: () => null }, 2), null);
});
