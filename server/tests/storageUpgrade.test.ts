import assert from "node:assert/strict";
import test from "node:test";

// Zone-less stored strings must be read as UTC. Run in a non-UTC zone so a
// UTC machine (like CI) can't hide them being read as local time.
process.env.TZ = "America/New_York";

const { upgradeSavedAnswers, upgradeStoredTimestamps } =
  await import("../../src/lib/storageUpgrade");

class MemoryStorage implements Storage {
  private items = new Map<string, string>();
  get length() {
    return this.items.size;
  }
  clear() {
    this.items.clear();
  }
  getItem(key: string) {
    return this.items.get(key) ?? null;
  }
  key(index: number) {
    return Array.from(this.items.keys())[index] ?? null;
  }
  removeItem(key: string) {
    this.items.delete(key);
  }
  setItem(key: string, value: string) {
    this.items.set(key, value);
  }
}

const json = (storage: Storage, key: string) => JSON.parse(storage.getItem(key)!);

test("browser storage from before schema 20 is converted once", () => {
  const storage = new MemoryStorage();
  storage.setItem(
    "mytv_local_library_p1",
    JSON.stringify({
      shows: [
        {
          id: "s1",
          lastWatchedAt: "2026-10-31T23:48:13.198Z",
          createdAt: "2026-04-30 17:34:15",
          lastAiredDate: "2026-10-26",
          tmdbData: { first_air_date: "2013-07-01" },
        },
      ],
      sources: [{ id: "src1", suspendedAt: null, updatedAt: "2026-05-02 16:16:14" }],
      recommendations: [],
      contacts: [],
    }),
  );
  storage.setItem("mytv_local_library_seeded_p1", "1");
  storage.setItem(
    "mytv_local_ops_p1",
    JSON.stringify([
      {
        operationId: "op1",
        createdAt: "2026-11-01T01:25:41.073Z",
        appliedAt: null,
        payload: { isArchived: 1, lastWatchedAt: "2026-11-01T01:25:41.073Z" },
      },
    ]),
  );
  storage.setItem(
    "mytv_sync_queue",
    JSON.stringify([
      {
        url: "/api/shows/s1",
        options: {
          method: "PATCH",
          body: JSON.stringify({ lastWatchedAt: "2026-11-01T01:25:41.073Z" }),
        },
        timestamp: 1793496341073,
        operation: { operationId: "op2", createdAt: "2026-11-01T01:25:41.073Z", payload: null },
      },
    ]),
  );
  storage.setItem("mytv_last_seen_pending_p1", "2026-11-01T00:00:00.000Z");

  upgradeStoredTimestamps(storage);

  const snapshot = json(storage, "mytv_local_library_p1");
  assert.deepEqual(snapshot.shows[0], {
    id: "s1",
    lastWatchedAt: Date.UTC(2026, 9, 31, 23, 48, 13, 198),
    createdAt: Date.UTC(2026, 3, 30, 17, 34, 15),
    lastAiredDate: "2026-10-26",
    tmdbData: { first_air_date: "2013-07-01" },
  });
  assert.deepEqual(snapshot.sources[0], {
    id: "src1",
    suspendedAt: null,
    updatedAt: Date.UTC(2026, 4, 2, 16, 16, 14),
  });
  assert.equal(storage.getItem("mytv_local_library_seeded_p1"), "1");

  const [operation] = json(storage, "mytv_local_ops_p1");
  assert.equal(operation.createdAt, Date.UTC(2026, 10, 1, 1, 25, 41, 73));
  assert.equal(operation.payload.lastWatchedAt, Date.UTC(2026, 10, 1, 1, 25, 41, 73));

  const [queued] = json(storage, "mytv_sync_queue");
  assert.equal(queued.operation.createdAt, Date.UTC(2026, 10, 1, 1, 25, 41, 73));
  assert.equal(JSON.parse(queued.options.body).lastWatchedAt, Date.UTC(2026, 10, 1, 1, 25, 41, 73));

  assert.equal(storage.getItem("mytv_last_seen_pending_p1"), String(Date.UTC(2026, 10, 1)));

  // A second run leaves upgraded data alone.
  storage.setItem("mytv_last_seen_pending_p1", "not touched again");
  upgradeStoredTimestamps(storage);
  assert.equal(storage.getItem("mytv_last_seen_pending_p1"), "not touched again");
});

test("saved answers move to the selected profile's keys once", () => {
  const storage = new MemoryStorage();
  storage.setItem("mytv_profile_id", "p1");
  storage.setItem("mytv_fallback_/api/shows", JSON.stringify([{ id: "s1" }]));
  storage.setItem("mytv_fallback_/api/profiles", JSON.stringify([{ id: "p1" }]));
  storage.setItem("mytv_fallback_/api/export", JSON.stringify({ big: true }));
  storage.setItem("mytv_fallback_/api/tmdb/search", JSON.stringify({ results: [] }));
  // Already saved under the new key: the newer copy is kept.
  storage.setItem("mytv_fallback_/api/sources", JSON.stringify([{ id: "old" }]));
  storage.setItem("mytv_fallback_p1:/api/sources", JSON.stringify([{ id: "new" }]));

  upgradeSavedAnswers(storage);

  assert.deepEqual(json(storage, "mytv_fallback_p1:/api/shows"), [{ id: "s1" }]);
  assert.deepEqual(json(storage, "mytv_fallback_p1:/api/profiles"), [{ id: "p1" }]);
  assert.deepEqual(json(storage, "mytv_fallback_p1:/api/sources"), [{ id: "new" }]);
  assert.equal(storage.getItem("mytv_fallback_p1:/api/export"), null);
  assert.equal(storage.getItem("mytv_fallback_p1:/api/tmdb/search"), null);
  const leftovers = Array.from({ length: storage.length }, (_, i) => storage.key(i)).filter((key) =>
    key?.startsWith("mytv_fallback_/"),
  );
  assert.deepEqual(leftovers, []);

  // Once only: a later old-style key is left alone.
  storage.setItem("mytv_fallback_/api/shows", JSON.stringify([]));
  upgradeSavedAnswers(storage);
  assert.deepEqual(json(storage, "mytv_fallback_p1:/api/shows"), [{ id: "s1" }]);
});
