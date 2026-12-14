import assert from "node:assert/strict";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import test from "node:test";

const tempDir = fs.mkdtempSync(path.join(os.tmpdir(), "mytv-sync-applier-"));
process.env.DB_NAME = path.join(tempDir, "test.db");

const { db } = await import("../db");
const { applySyncOperation } = await import("../services/syncApplier");

test.after(() => {
  db.close();
  fs.rmSync(tempDir, { recursive: true, force: true });
});

test.beforeEach(() => {
  db.exec(
    "DELETE FROM sync_tombstones; DELETE FROM sync_field_edits; DELETE FROM shows; DELETE FROM sources; DELETE FROM recommendations; DELETE FROM contacts; DELETE FROM received_recommendations; DELETE FROM sent_recommendations;",
  );
});

test("applies show updates with JSON and boolean payload values", () => {
  db.prepare(
    `
    INSERT INTO shows (
      id, profileId, title, service, tmdbId, currentSeason, currentEpisode,
      status, posterUrl, tmdbData, isArchived, createdAt, updatedAt
    )
    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
  `,
  ).run(
    "show-1",
    "profile-1",
    "Original title",
    "Original service",
    101,
    1,
    2,
    "watching",
    "/poster-old.jpg",
    JSON.stringify({ id: 101, name: "Original title" }),
    0,
    1782036000000,
    1782036000000,
  );

  const result = applySyncOperation(
    {
      operationId: "op-show-1",
      profileId: "profile-1",
      deviceId: "device-1",
      entityType: "show",
      entityId: "show-1",
      action: "update",
      payload: {
        id: "show-1",
        profileId: "profile-1",
        title: "Updated title",
        tmdbData: {
          id: 202,
          name: "Updated title",
          seasons: [{ season_number: 1, episode_count: 8 }],
        },
        isArchived: true,
        updatedAt: 1782043200000,
      },
      createdAt: 1782043200000,
    },
    {
      profileId: "profile-1",
    },
  );

  assert.equal(result.status, "applied");
  const row = db
    .prepare("SELECT * FROM shows WHERE id = ? AND profileId = ?")
    .get("show-1", "profile-1") as Record<string, unknown> | undefined;
  assert.ok(row);
  assert.equal(row?.title, "Updated title");
  assert.equal(row?.isArchived, 1);
  assert.equal(row?.updatedAt, 1782043200000);
  assert.equal(typeof row?.tmdbData, "string");
  assert.deepEqual(JSON.parse(row?.tmdbData as string), {
    id: 202,
    name: "Updated title",
    seasons: [{ season_number: 1, episode_count: 8 }],
  });
});

test("skips stale show progress version updates that do not move ahead", () => {
  db.prepare(
    `
    INSERT INTO shows (
      id, profileId, title, currentSeason, currentEpisode,
      progressVersion, status, createdAt, updatedAt
    )
    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
  `,
  ).run(
    "show-progress-stale",
    "profile-1",
    "Progress show",
    6,
    2,
    4,
    "watching",
    1782036000000,
    1782036000000,
  );

  const result = applySyncOperation(
    {
      operationId: "op-show-progress-stale",
      profileId: "profile-1",
      deviceId: "device-1",
      entityType: "show",
      entityId: "show-progress-stale",
      action: "update",
      payload: {
        id: "show-progress-stale",
        profileId: "profile-1",
        currentSeason: 6,
        currentEpisode: 1,
        baseVersions: { progress: 3 },
        updatedAt: 1782046800000,
      },
      createdAt: 1782046800000,
    },
    {
      profileId: "profile-1",
    },
  );

  assert.equal(result.status, "skipped");
  assert.equal(result.reason, "stale show progress version");
  const row = db
    .prepare("SELECT currentSeason, currentEpisode, progressVersion FROM shows WHERE id = ?")
    .get("show-progress-stale") as Record<string, unknown>;
  assert.equal(row.currentSeason, 6);
  assert.equal(row.currentEpisode, 2);
  assert.equal(row.progressVersion, 4);
});

test("applies stale show progress version updates that move farther ahead", () => {
  db.prepare(
    `
    INSERT INTO shows (
      id, profileId, title, currentSeason, currentEpisode,
      progressVersion, status, createdAt, updatedAt
    )
    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
  `,
  ).run(
    "show-progress-ahead",
    "profile-1",
    "Progress show",
    6,
    1,
    4,
    "watching",
    1782036000000,
    1782036000000,
  );

  const result = applySyncOperation(
    {
      operationId: "op-show-progress-ahead",
      profileId: "profile-1",
      deviceId: "device-1",
      entityType: "show",
      entityId: "show-progress-ahead",
      action: "update",
      payload: {
        id: "show-progress-ahead",
        profileId: "profile-1",
        currentSeason: 6,
        currentEpisode: 2,
        baseVersions: { progress: 3 },
        updatedAt: 1782046800000,
      },
      createdAt: 1782046800000,
    },
    {
      profileId: "profile-1",
    },
  );

  assert.equal(result.status, "applied");
  assert.equal(result.canonicalPayload?.progressVersion, 5);
  const row = db
    .prepare("SELECT currentSeason, currentEpisode, progressVersion FROM shows WHERE id = ?")
    .get("show-progress-ahead") as Record<string, unknown>;
  assert.equal(row.currentSeason, 6);
  assert.equal(row.currentEpisode, 2);
  assert.equal(row.progressVersion, 5);
});

test("applies source updates with boolean payload values", () => {
  db.prepare(
    `
    INSERT INTO sources (id, profileId, name, type, isActive, updatedAt)
    VALUES (?, ?, ?, ?, ?, ?)
  `,
  ).run("source-1", "profile-1", "Original source", "streaming", 1, 1782036000000);

  const result = applySyncOperation(
    {
      operationId: "op-source-1",
      profileId: "profile-1",
      deviceId: "device-1",
      entityType: "source",
      entityId: "source-1",
      action: "update",
      payload: {
        id: "source-1",
        profileId: "profile-1",
        name: "Updated source",
        isActive: false,
        updatedAt: 1782043200000,
      },
      createdAt: 1782043200000,
    },
    {
      profileId: "profile-1",
    },
  );

  assert.equal(result.status, "applied");
  const row = db
    .prepare("SELECT * FROM sources WHERE id = ? AND profileId = ?")
    .get("source-1", "profile-1") as Record<string, unknown> | undefined;
  assert.ok(row);
  assert.equal(row?.name, "Updated source");
  assert.equal(row?.isActive, 0);
  assert.equal(row?.availabilityVersion, 2);
  assert.equal(result.canonicalPayload?.availabilityVersion, 2);
  assert.equal(row?.updatedAt, 1782043200000);
});

test("a synced source with no name or an unknown type is skipped", () => {
  db.prepare(
    "INSERT INTO sources (id, profileId, name, type, isActive, updatedAt) VALUES ('source-typed', 'profile-1', 'Typed', 'ota', 1, 1000)",
  ).run();
  const apply = (action: "create" | "update", id: string, fields: Record<string, unknown>) =>
    applySyncOperation(
      {
        operationId: `op-${id}-${JSON.stringify(fields)}`,
        profileId: "profile-1",
        deviceId: "device-1",
        entityType: "source",
        entityId: id,
        action,
        payload: { id, updatedAt: 2000, ...fields },
        createdAt: 2000,
      },
      { profileId: "profile-1" },
    );

  assert.deepEqual(apply("create", "source-cable", { name: "Cable", type: "cable" }), {
    status: "skipped",
    reason: "invalid source type",
  });
  assert.equal(db.prepare("SELECT 1 FROM sources WHERE id = 'source-cable'").get(), undefined);
  assert.equal(apply("update", "source-typed", { type: null }).reason, "invalid source type");
  assert.equal(apply("update", "source-typed", { type: "cable" }).reason, "invalid source type");
  assert.equal(apply("update", "source-typed", { name: "  " }).reason, "missing source name");
  assert.deepEqual(db.prepare("SELECT name, type FROM sources WHERE id = 'source-typed'").get(), {
    name: "Typed",
    type: "ota",
  });
});

test("skips stale source availability version updates", () => {
  db.prepare(
    `
    INSERT INTO sources (
      id, profileId, name, type, isActive, suspendedAt,
      availabilityVersion, updatedAt
    )
    VALUES (?, ?, ?, ?, ?, ?, ?, ?)
  `,
  ).run(
    "source-versioned",
    "profile-1",
    "Versioned source",
    "streaming",
    1,
    null,
    3,
    1782043200000,
  );

  const result = applySyncOperation(
    {
      operationId: "op-source-stale-availability",
      profileId: "profile-1",
      deviceId: "device-1",
      entityType: "source",
      entityId: "source-versioned",
      action: "update",
      payload: {
        id: "source-versioned",
        profileId: "profile-1",
        isActive: false,
        suspendedAt: 1782036000000,
        baseVersions: {
          availability: 2,
        },
        updatedAt: 1782046800000,
      },
      createdAt: 1782046800000,
    },
    {
      profileId: "profile-1",
    },
  );

  assert.equal(result.status, "skipped");
  assert.equal(result.reason, "stale source availability version");
  const row = db
    .prepare("SELECT * FROM sources WHERE id = ? AND profileId = ?")
    .get("source-versioned", "profile-1") as Record<string, unknown> | undefined;
  assert.ok(row);
  assert.equal(row?.isActive, 1);
  assert.equal(row?.suspendedAt, null);
  assert.equal(row?.availabilityVersion, 3);
});

test("applies current source concern updates despite newer unrelated row timestamp", () => {
  db.prepare(
    `
    INSERT INTO sources (
      id, profileId, name, type, isActive,
      detailsVersion, availabilityVersion, updatedAt
    )
    VALUES (?, ?, ?, ?, ?, ?, ?, ?)
  `,
  ).run(
    "source-current-concern",
    "profile-1",
    "Newer renamed source",
    "streaming",
    1,
    4,
    2,
    1782050400000,
  );

  const result = applySyncOperation(
    {
      operationId: "op-source-current-concern",
      profileId: "profile-1",
      deviceId: "device-1",
      entityType: "source",
      entityId: "source-current-concern",
      action: "update",
      payload: {
        id: "source-current-concern",
        profileId: "profile-1",
        isActive: false,
        baseVersions: {
          availability: 2,
        },
        updatedAt: 1782046800000,
      },
      createdAt: 1782046800000,
    },
    {
      profileId: "profile-1",
    },
  );

  assert.equal(result.status, "applied");
  const row = db
    .prepare("SELECT * FROM sources WHERE id = ? AND profileId = ?")
    .get("source-current-concern", "profile-1") as Record<string, unknown> | undefined;
  assert.ok(row);
  assert.equal(row?.name, "Newer renamed source");
  assert.equal(row?.detailsVersion, 4);
  assert.equal(row?.isActive, 0);
  assert.equal(row?.availabilityVersion, 3);
});

test("skips stale source details version updates", () => {
  db.prepare(
    `
    INSERT INTO sources (
      id, profileId, name, type, networkName,
      detailsVersion, updatedAt
    )
    VALUES (?, ?, ?, ?, ?, ?, ?)
  `,
  ).run(
    "source-stale-details",
    "profile-1",
    "Current name",
    "streaming",
    "Current network",
    4,
    1782043200000,
  );

  const result = applySyncOperation(
    {
      operationId: "op-source-stale-details",
      profileId: "profile-1",
      deviceId: "device-1",
      entityType: "source",
      entityId: "source-stale-details",
      action: "update",
      payload: {
        id: "source-stale-details",
        profileId: "profile-1",
        name: "Old offline rename",
        networkName: "Old offline network",
        baseVersions: {
          details: 3,
        },
        updatedAt: 1782046800000,
      },
      createdAt: 1782046800000,
    },
    {
      profileId: "profile-1",
    },
  );

  assert.equal(result.status, "skipped");
  assert.equal(result.reason, "stale source details version");
  const row = db
    .prepare("SELECT * FROM sources WHERE id = ? AND profileId = ?")
    .get("source-stale-details", "profile-1") as Record<string, unknown> | undefined;
  assert.ok(row);
  assert.equal(row?.name, "Current name");
  assert.equal(row?.networkName, "Current network");
  assert.equal(row?.detailsVersion, 4);
});

test("skips stale source relationship version updates", () => {
  db.prepare(
    `
    INSERT INTO sources (id, profileId, name, type, updatedAt)
    VALUES (?, ?, ?, ?, ?), (?, ?, ?, ?, ?)
  `,
  ).run(
    "source-current-provider",
    "profile-1",
    "Current Provider",
    "streaming",
    1782043200000,
    "source-stale-relationship",
    "profile-1",
    "Relationship source",
    "streaming",
    1782043200000,
  );
  db.prepare(
    `
    UPDATE sources
    SET providedBySourceId = ?, relationshipVersion = ?
    WHERE id = ? AND profileId = ?
  `,
  ).run("source-current-provider", 5, "source-stale-relationship", "profile-1");

  const result = applySyncOperation(
    {
      operationId: "op-source-stale-relationship",
      profileId: "profile-1",
      deviceId: "device-1",
      entityType: "source",
      entityId: "source-stale-relationship",
      action: "update",
      payload: {
        id: "source-stale-relationship",
        profileId: "profile-1",
        providedBySourceId: null,
        baseVersions: {
          relationships: 4,
        },
        updatedAt: 1782046800000,
      },
      createdAt: 1782046800000,
    },
    {
      profileId: "profile-1",
    },
  );

  assert.equal(result.status, "skipped");
  assert.equal(result.reason, "stale source relationship version");
  const row = db
    .prepare("SELECT * FROM sources WHERE id = ? AND profileId = ?")
    .get("source-stale-relationship", "profile-1") as Record<string, unknown> | undefined;
  assert.ok(row);
  assert.equal(row?.providedBySourceId, "source-current-provider");
  assert.equal(row?.relationshipVersion, 5);
});

test("skips source relationship updates that would create invalid links", () => {
  db.prepare(
    `
    INSERT INTO sources (id, profileId, name, type, relationshipVersion, updatedAt)
    VALUES (?, ?, ?, ?, ?, ?)
  `,
  ).run(
    "source-invalid-relationship",
    "profile-1",
    "Invalid Relationship",
    "streaming",
    2,
    1782043200000,
  );

  const result = applySyncOperation(
    {
      operationId: "op-source-invalid-relationship",
      profileId: "profile-1",
      deviceId: "device-1",
      entityType: "source",
      entityId: "source-invalid-relationship",
      action: "update",
      payload: {
        id: "source-invalid-relationship",
        profileId: "profile-1",
        aliasForSourceId: "source-invalid-relationship",
        baseVersions: {
          relationships: 2,
        },
        updatedAt: 1782046800000,
      },
      createdAt: 1782046800000,
    },
    {
      profileId: "profile-1",
    },
  );

  assert.equal(result.status, "skipped");
  assert.match(result.reason ?? "", /^invalid source relationship:/);
  const row = db
    .prepare("SELECT * FROM sources WHERE id = ? AND profileId = ?")
    .get("source-invalid-relationship", "profile-1") as Record<string, unknown> | undefined;
  assert.ok(row);
  assert.equal(row?.aliasForSourceId, null);
  assert.equal(row?.relationshipVersion, 2);
});

test("skips source creates that reference missing source relationships", () => {
  const result = applySyncOperation(
    {
      operationId: "op-source-invalid-create",
      profileId: "profile-1",
      deviceId: "device-1",
      entityType: "source",
      entityId: "source-invalid-create",
      action: "create",
      payload: {
        id: "source-invalid-create",
        profileId: "profile-1",
        name: "Invalid Create",
        type: "streaming",
        providedBySourceId: "missing-provider",
        updatedAt: 1782046800000,
      },
      createdAt: 1782046800000,
    },
    {
      profileId: "profile-1",
    },
  );

  assert.equal(result.status, "skipped");
  assert.match(result.reason ?? "", /^invalid source relationship:/);
  const row = db
    .prepare("SELECT * FROM sources WHERE id = ? AND profileId = ?")
    .get("source-invalid-create", "profile-1") as Record<string, unknown> | undefined;
  assert.equal(row, undefined);
});

test("skips source creates with duplicate names in the active source scope", () => {
  db.prepare(
    `
    INSERT INTO sources (id, profileId, name, type, updatedAt)
    VALUES (?, ?, ?, ?, ?)
  `,
  ).run("source-existing-name", "profile-1", "Netflix", "streaming", 1782043200000);

  const result = applySyncOperation(
    {
      operationId: "op-source-duplicate-create",
      profileId: "profile-1",
      deviceId: "device-1",
      entityType: "source",
      entityId: "source-duplicate-create",
      action: "create",
      payload: {
        id: "source-duplicate-create",
        profileId: "profile-1",
        name: "netflix",
        type: "streaming",
        updatedAt: 1782046800000,
      },
      createdAt: 1782046800000,
    },
    {
      profileId: "profile-1",
    },
  );

  assert.equal(result.status, "skipped");
  assert.equal(result.reason, "duplicate source name");
  const row = db
    .prepare("SELECT * FROM sources WHERE id = ? AND profileId = ?")
    .get("source-duplicate-create", "profile-1") as Record<string, unknown> | undefined;
  assert.equal(row, undefined);
});

test("skips source renames with duplicate names in the active source scope", () => {
  db.prepare(
    `
    INSERT INTO sources (id, profileId, name, type, detailsVersion, updatedAt)
    VALUES (?, ?, ?, ?, ?, ?), (?, ?, ?, ?, ?, ?)
  `,
  ).run(
    "source-existing-rename-name",
    "profile-1",
    "Hulu",
    "streaming",
    1,
    1782043200000,
    "source-rename-duplicate",
    "profile-1",
    "Old Name",
    "streaming",
    2,
    1782043200000,
  );

  const result = applySyncOperation(
    {
      operationId: "op-source-duplicate-rename",
      profileId: "profile-1",
      deviceId: "device-1",
      entityType: "source",
      entityId: "source-rename-duplicate",
      action: "update",
      payload: {
        id: "source-rename-duplicate",
        profileId: "profile-1",
        name: "hulu",
        baseVersions: {
          details: 2,
        },
        updatedAt: 1782046800000,
      },
      createdAt: 1782046800000,
    },
    {
      profileId: "profile-1",
    },
  );

  assert.equal(result.status, "skipped");
  assert.equal(result.reason, "duplicate source name");
  const row = db
    .prepare("SELECT * FROM sources WHERE id = ? AND profileId = ?")
    .get("source-rename-duplicate", "profile-1") as Record<string, unknown> | undefined;
  assert.ok(row);
  assert.equal(row?.name, "Old Name");
  assert.equal(row?.detailsVersion, 2);
});

test("applies newer recommendation updates with editable fields", () => {
  db.prepare(
    `
    INSERT INTO recommendations (id, profileId, title, notes, service, tmdbId, posterUrl, createdAt, updatedAt)
    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
  `,
  ).run(
    "rec-1",
    "profile-1",
    "Original title",
    "Original notes",
    "Original service",
    101,
    "/poster-old.jpg",
    1782036000000,
    1782036000000,
  );

  const result = applySyncOperation(
    {
      operationId: "op-rec-1",
      profileId: "profile-1",
      deviceId: "device-1",
      entityType: "recommendation",
      entityId: "rec-1",
      action: "update",
      payload: {
        id: "rec-1",
        profileId: "profile-1",
        title: "Updated title",
        // A device from before recommender rows; the field is ignored.
        recommender: "Updated recommender",
        notes: "Updated notes",
        service: "Updated service",
        tmdbId: 202,
        posterUrl: "/poster-new.jpg",
        updatedAt: 1782043200000,
      },
      createdAt: 1782043200000,
    },
    {
      profileId: "profile-1",
    },
  );

  assert.equal(result.status, "applied");
  const row = db
    .prepare("SELECT * FROM recommendations WHERE id = ? AND profileId = ?")
    .get("rec-1", "profile-1") as Record<string, unknown> | undefined;
  assert.ok(row);
  assert.equal(row?.title, "Updated title");
  assert.equal(row?.recommender, undefined);
  assert.equal(row?.notes, "Updated notes");
  assert.equal(row?.service, "Updated service");
  assert.equal(row?.tmdbId, 202);
  assert.equal(row?.posterUrl, "/poster-new.jpg");
  assert.equal(row?.updatedAt, 1782043200000);
});

test("skips stale contact updates and preserves newer local data", () => {
  db.prepare(
    `
    INSERT INTO contacts (id, profileId, name, friendProfileId, updatedAt)
    VALUES (?, ?, ?, ?, ?)
  `,
  ).run("contact-1", "profile-1", "Local name", "friend-local", 1782043200000);
  // The newer local data was an edit, and edits record their fields' times.
  for (const field of ["name", "friendProfileId"]) {
    db.prepare(
      "INSERT INTO sync_field_edits (profileId, entityType, entityId, field, editedAt) VALUES ('profile-1', 'contact', 'contact-1', ?, 1782043200000)",
    ).run(field);
  }

  const result = applySyncOperation(
    {
      operationId: "op-contact-1",
      profileId: "profile-1",
      deviceId: "device-1",
      entityType: "contact",
      entityId: "contact-1",
      action: "update",
      payload: {
        id: "contact-1",
        profileId: "profile-1",
        name: "Remote name",
        friendProfileId: "friend-remote",
        updatedAt: 1782036000000,
      },
      createdAt: 1782036000000,
    },
    {
      profileId: "profile-1",
    },
  );

  assert.equal(result.status, "skipped");
  assert.equal(result.reason, "stale contact update");
  const row = db
    .prepare("SELECT * FROM contacts WHERE id = ? AND profileId = ?")
    .get("contact-1", "profile-1") as Record<string, unknown> | undefined;
  assert.ok(row);
  assert.equal(row?.name, "Local name");
  assert.equal(row?.friendProfileId, "friend-local");
  assert.equal(row?.updatedAt, 1782043200000);
});

test("a synced friend linked to its own profile is kept by name alone", () => {
  const apply = (action: "create" | "update", friendProfileId: string, createdAt: number) =>
    applySyncOperation(
      {
        operationId: `op-self-friend-${action}`,
        profileId: "profile-1",
        deviceId: "device-1",
        entityType: "contact",
        entityId: "self-friend",
        action,
        payload: { id: "self-friend", name: "Me", friendProfileId, updatedAt: createdAt },
        createdAt,
      },
      { profileId: "profile-1" },
    );
  const link = () =>
    (
      db.prepare("SELECT friendProfileId FROM contacts WHERE id = 'self-friend'").get() as {
        friendProfileId: string | null;
      }
    ).friendProfileId;

  assert.equal(apply("create", "profile-1", 1000).status, "applied");
  assert.equal(link(), null);
  db.prepare("UPDATE contacts SET friendProfileId = 'pat-profile' WHERE id = 'self-friend'").run();
  assert.equal(apply("update", "profile-1", 2000).status, "applied");
  assert.equal(link(), null);
});

test("recommendation sync operations round-trip create, update, and delete", () => {
  const createResult = applySyncOperation(
    {
      operationId: "op-rec-create",
      profileId: "profile-1",
      deviceId: "device-1",
      entityType: "recommendation",
      entityId: "rec-round-trip",
      action: "create",
      payload: {
        id: "rec-round-trip",
        profileId: "profile-1",
        title: "Created title",
        recommender: "Created recommender",
        notes: "Created notes",
        service: "Created service",
        tmdbId: 303,
        posterUrl: "/poster-created.jpg",
        updatedAt: 1782032400000,
      },
      createdAt: 1782032400000,
    },
    {
      profileId: "profile-1",
    },
  );

  assert.equal(createResult.status, "applied");
  let row = db
    .prepare("SELECT * FROM recommendations WHERE id = ? AND profileId = ?")
    .get("rec-round-trip", "profile-1") as Record<string, unknown> | undefined;
  assert.ok(row);
  assert.equal(row?.title, "Created title");
  assert.equal(row?.updatedAt, 1782032400000);

  const updateResult = applySyncOperation(
    {
      operationId: "op-rec-update",
      profileId: "profile-1",
      deviceId: "device-1",
      entityType: "recommendation",
      entityId: "rec-round-trip",
      action: "update",
      payload: {
        id: "rec-round-trip",
        profileId: "profile-1",
        title: "Updated title",
        notes: "Updated notes",
        updatedAt: 1782039600000,
      },
      createdAt: 1782039600000,
    },
    {
      profileId: "profile-1",
    },
  );

  assert.equal(updateResult.status, "applied");
  row = db
    .prepare("SELECT * FROM recommendations WHERE id = ? AND profileId = ?")
    .get("rec-round-trip", "profile-1") as Record<string, unknown> | undefined;
  assert.ok(row);
  assert.equal(row?.title, "Updated title");
  assert.equal(row?.notes, "Updated notes");
  assert.equal(row?.service, "Created service");
  assert.equal(row?.updatedAt, 1782039600000);

  const deleteResult = applySyncOperation(
    {
      operationId: "op-rec-delete",
      profileId: "profile-1",
      deviceId: "device-1",
      entityType: "recommendation",
      entityId: "rec-round-trip",
      action: "delete",
      payload: {
        id: "rec-round-trip",
        profileId: "profile-1",
      },
      createdAt: 1782043200000,
    },
    {
      profileId: "profile-1",
    },
  );

  assert.equal(deleteResult.status, "applied");
  row = db
    .prepare("SELECT * FROM recommendations WHERE id = ? AND profileId = ?")
    .get("rec-round-trip", "profile-1") as Record<string, unknown> | undefined;
  assert.equal(row, undefined);
});

test("delete tombstones prevent stale show resurrection", () => {
  const deleteResult = applySyncOperation(
    {
      operationId: "op-show-delete-tombstone",
      profileId: "profile-1",
      deviceId: "device-1",
      entityType: "show",
      entityId: "show-deleted",
      action: "delete",
      payload: {
        id: "show-deleted",
        profileId: "profile-1",
      },
      createdAt: 1782043200000,
    },
    {
      profileId: "profile-1",
    },
  );

  assert.equal(deleteResult.status, "applied");
  const tombstone = db
    .prepare(
      "SELECT * FROM sync_tombstones WHERE profileId = ? AND entityType = ? AND entityId = ?",
    )
    .get("profile-1", "show", "show-deleted") as Record<string, unknown> | undefined;
  assert.ok(tombstone);
  assert.equal(tombstone.deletedAt, 1782043200000);

  const staleCreateResult = applySyncOperation(
    {
      operationId: "op-show-stale-create",
      profileId: "profile-1",
      deviceId: "device-2",
      entityType: "show",
      entityId: "show-deleted",
      action: "create",
      payload: {
        id: "show-deleted",
        profileId: "profile-1",
        title: "Old offline copy",
        status: "watching",
        updatedAt: 1782036000000,
      },
      createdAt: 1782036000000,
    },
    {
      profileId: "profile-1",
    },
  );

  assert.equal(staleCreateResult.status, "skipped");
  assert.equal(staleCreateResult.reason, "stale show create after delete");
  const row = db
    .prepare("SELECT * FROM shows WHERE id = ? AND profileId = ?")
    .get("show-deleted", "profile-1") as Record<string, unknown> | undefined;
  assert.equal(row, undefined);
});

// A device that keeps its copy of a row deleted elsewhere sends a create
// stamped after the delete, which brings the row back.
test("a create newer than the delete restores the row", () => {
  const context = { profileId: "profile-1" };
  applySyncOperation(
    {
      operationId: "op-show-delete-before-keep",
      profileId: "profile-1",
      deviceId: "device-1",
      entityType: "show",
      entityId: "show-kept",
      action: "delete",
      payload: { id: "show-kept", profileId: "profile-1" },
      createdAt: 1782043200000,
    },
    context,
  );

  const keptCreate = applySyncOperation(
    {
      operationId: "op-show-kept-create",
      profileId: "profile-1",
      deviceId: "device-2",
      entityType: "show",
      entityId: "show-kept",
      action: "create",
      payload: {
        id: "show-kept",
        profileId: "profile-1",
        title: "Kept on device 2",
        status: "watching",
        currentSeason: 2,
        currentEpisode: 3,
        updatedAt: 1782043300000,
      },
      createdAt: 1782043300000,
    },
    context,
  );

  assert.equal(keptCreate.status, "applied");
  const row = db
    .prepare("SELECT * FROM shows WHERE id = ? AND profileId = ?")
    .get("show-kept", "profile-1") as Record<string, unknown> | undefined;
  assert.equal(row?.title, "Kept on device 2");
  assert.equal(row?.currentEpisode, 3);
  const tombstone = db
    .prepare("SELECT * FROM sync_tombstones WHERE entityType = ? AND entityId = ?")
    .get("show", "show-kept");
  assert.equal(tombstone, undefined);
});

// Receipts are only ever created, so a replayed create changes nothing.
test("received creates apply once and other actions are refused", () => {
  const context = { profileId: "profile-1" };
  const create = (operationId: string, title: string) =>
    applySyncOperation(
      {
        operationId,
        profileId: "profile-1",
        deviceId: "device-1",
        entityType: "received",
        entityId: "receipt-1",
        action: "create",
        payload: {
          id: "receipt-1",
          profileId: "profile-1",
          tmdbId: 95396,
          contactId: "contact-alice",
          friendProfileId: "alice-profile",
          title,
          receivedAt: 1782864000000,
        },
        createdAt: 1782864000000,
      },
      context,
    );

  assert.equal(create("op-1", "Severance").status, "applied");
  create("op-2", "Replayed");
  const rows = db
    .prepare("SELECT title, friendProfileId, receivedAt FROM received_recommendations")
    .all();
  assert.deepEqual(rows, [
    { title: "Severance", friendProfileId: "alice-profile", receivedAt: 1782864000000 },
  ]);

  const update = applySyncOperation(
    {
      operationId: "op-3",
      profileId: "profile-1",
      deviceId: "device-1",
      entityType: "received",
      entityId: "receipt-1",
      action: "delete",
      payload: { id: "receipt-1" },
      createdAt: 1782864000001,
    },
    context,
  );
  assert.equal(update.status, "skipped");
  assert.equal(
    (
      db.prepare("SELECT COUNT(*) AS count FROM received_recommendations").get() as {
        count: number;
      }
    ).count,
    1,
  );
});

test("a pushed recommendation create keeps its TMDB details", () => {
  const result = applySyncOperation(
    {
      operationId: "op-rec-details",
      profileId: "profile-1",
      deviceId: "device-1",
      entityType: "recommendation",
      entityId: "rec-details",
      action: "create",
      payload: {
        id: "rec-details",
        profileId: "profile-1",
        title: "Severance",
        tmdbId: 95396,
        tmdbData: { id: 95396, first_air_date: "2022-02-18", number_of_seasons: 2 },
        updatedAt: 1782032400000,
      },
      createdAt: 1782032400000,
    },
    { profileId: "profile-1" },
  );

  assert.equal(result.status, "applied");
  const row = db.prepare("SELECT tmdbData FROM recommendations WHERE id = 'rec-details'").get() as {
    tmdbData: string | null;
  };
  assert.deepEqual(JSON.parse(row.tmdbData!), {
    id: 95396,
    first_air_date: "2022-02-18",
    number_of_seasons: 2,
  });
});

// Devices send only the fields an edit changed (a rating, a contact's
// name), so an update must apply without the fields it leaves out and
// must not touch them.
test("partial updates apply only the fields they carry", () => {
  db.prepare(
    `INSERT INTO shows (id, profileId, title, currentSeason, currentEpisode,
       progressVersion, status, createdAt, updatedAt)
     VALUES ('show-p', 'profile-1', 'Severance', 1, 5, 6, 'watching', 1000, 1000)`,
  ).run();
  db.prepare(
    `INSERT INTO recommendations (id, profileId, title, notes, createdAt, updatedAt)
     VALUES ('rec-p', 'profile-1', 'Dark', 'old note', 1000, 1000)`,
  ).run();
  db.prepare(
    `INSERT INTO contacts (id, profileId, name, friendProfileId, updatedAt)
     VALUES ('contact-p', 'profile-1', 'Alex', 'alex', 1000)`,
  ).run();
  const context = { profileId: "profile-1" };
  const update = (entityType: string, entityId: string, fields: Record<string, unknown>) =>
    applySyncOperation(
      {
        operationId: `op-${entityId}`,
        profileId: "profile-1",
        deviceId: "device-1",
        entityType,
        entityId,
        action: "update",
        payload: { id: entityId, profileId: "profile-1", updatedAt: 2000, ...fields },
        createdAt: 2000,
      },
      context,
    );

  // An offline rating made at S1E3 after another device reached S1E5.
  assert.equal(update("show", "show-p", { rating: 2 }).status, "applied");
  assert.deepEqual(
    db
      .prepare(
        "SELECT rating, currentSeason, currentEpisode, progressVersion FROM shows WHERE id = 'show-p'",
      )
      .get(),
    { rating: 2, currentSeason: 1, currentEpisode: 5, progressVersion: 6 },
  );

  assert.equal(update("recommendation", "rec-p", { notes: "new note" }).status, "applied");
  assert.deepEqual(
    db.prepare("SELECT title, notes FROM recommendations WHERE id = 'rec-p'").get(),
    {
      title: "Dark",
      notes: "new note",
    },
  );

  assert.equal(update("contact", "contact-p", { friendProfileId: "alex-2" }).status, "applied");
  assert.deepEqual(
    db.prepare("SELECT name, friendProfileId FROM contacts WHERE id = 'contact-p'").get(),
    { name: "Alex", friendProfileId: "alex-2" },
  );

  // A name or title that is sent still may not be blank.
  assert.equal(update("contact", "contact-p", { name: "  " }).status, "skipped");
});

// Newest edit wins field by field (server/services/fieldEdits.ts), so two
// devices editing different fields of a show both keep their edits.
test("newest edit wins per field, not per row", () => {
  db.prepare(
    `INSERT INTO shows (id, profileId, title, currentSeason, currentEpisode,
       progressVersion, status, rating, comments, createdAt, updatedAt)
     VALUES ('show-f', 'profile-1', 'Severance', 1, 3, 1, 'watching', 3, 'old', 1000, 1000)`,
  ).run();
  const context = { profileId: "profile-1" };
  let n = 0;
  const edit = (at: number, fields: Record<string, unknown>) =>
    applySyncOperation(
      {
        operationId: `op-f-${++n}`,
        profileId: "profile-1",
        deviceId: `device-${n}`,
        entityType: "show",
        entityId: "show-f",
        action: "update",
        payload: { id: "show-f", updatedAt: at, ...fields },
        createdAt: at,
      },
      context,
    );
  const row = () =>
    db
      .prepare("SELECT currentEpisode, rating, comments, updatedAt FROM shows WHERE id = 'show-f'")
      .get();

  // Device B clicks Watched at 3000; device A's rating from 2000 arrives after.
  assert.equal(
    edit(3000, { currentSeason: 1, currentEpisode: 4, baseVersions: { progress: 1 } }).status,
    "applied",
  );
  const olderRating = edit(2000, { rating: 2 });
  assert.equal(olderRating.status, "applied");
  assert.deepEqual(olderRating.lostFields, []);
  // The row's time does not go back for the older edit.
  assert.deepEqual(row(), { currentEpisode: 4, rating: 2, comments: "old", updatedAt: 3000 });

  // The same field: the newer edit stays.
  assert.equal(edit(4000, { comments: "newer" }).status, "applied");
  const stale = edit(3500, { comments: "older" });
  assert.equal(stale.status, "skipped");
  assert.equal(stale.reason, "stale show update");

  // An edit of both kinds keeps what is newer and leaves the rest.
  const mixed = edit(3800, { comments: "older", rating: 2 });
  assert.equal(mixed.status, "applied");
  assert.deepEqual(mixed.lostFields, ["comments"]);
  assert.deepEqual(row(), { currentEpisode: 4, rating: 2, comments: "newer", updatedAt: 4000 });
});

test("a create for a show the server has keeps the newer copy of each field", () => {
  // The server's row came from another device that added the profile first.
  db.prepare(
    `INSERT INTO shows (id, profileId, title, currentSeason, currentEpisode,
       progressVersion, status, rating, comments, createdAt, updatedAt)
     VALUES ('show-c', 'profile-1', 'Severance', 1, 3, 1, 'watching', 1, 'server', 1000, 1000)`,
  ).run();
  const deviceCopy = {
    id: "show-c",
    profileId: "profile-1",
    title: "Severance",
    mediaType: "tv",
    currentSeason: 1,
    currentEpisode: 3,
    progressVersion: 1,
    status: "watching",
    rating: 1,
    comments: "server",
  };
  let n = 0;
  const push = (action: string, at: number, fields: Record<string, unknown>) =>
    applySyncOperation(
      {
        operationId: `op-c-${++n}`,
        profileId: "profile-1",
        deviceId: "device-b",
        entityType: "show",
        entityId: "show-c",
        action,
        payload: {
          ...(action === "create" ? deviceCopy : { id: "show-c" }),
          ...fields,
          updatedAt: at,
        },
        createdAt: at,
      },
      { profileId: "profile-1" },
    );
  const row = () =>
    db
      .prepare(
        "SELECT currentEpisode, progressVersion, rating, comments FROM shows WHERE id = 'show-c'",
      )
      .get();

  // A copy older than the server's loses, and says so.
  const older = push("create", 500, { rating: 2 });
  assert.equal(older.status, "applied");
  assert.deepEqual(older.lostFields, ["rating"]);
  assert.deepEqual(row(), { currentEpisode: 3, progressVersion: 1, rating: 1, comments: "server" });

  // A newer copy wins, position included.
  const newer = push("create", 2000, { rating: 2, currentEpisode: 5 });
  assert.equal(newer.status, "applied");
  assert.deepEqual(newer.lostFields, []);
  assert.deepEqual(row(), { currentEpisode: 5, progressVersion: 2, rating: 2, comments: "server" });
  assert.equal((newer.canonicalPayload as Record<string, unknown>).rating, 2);

  // Sent again, it changes nothing.
  const again = push("create", 2000, { rating: 2, currentEpisode: 5 });
  assert.deepEqual(again.lostFields, []);
  assert.deepEqual(row(), { currentEpisode: 5, progressVersion: 2, rating: 2, comments: "server" });

  // Each field against its own edit: the comments edited here since win,
  // the rating last edited before this copy loses to it.
  assert.equal(push("update", 3000, { comments: "edited here" }).status, "applied");
  const mixed = push("create", 2500, { rating: 3, currentEpisode: 5, comments: "device" });
  assert.deepEqual(mixed.lostFields, ["comments"]);
  assert.deepEqual(row(), {
    currentEpisode: 5,
    progressVersion: 2,
    rating: 3,
    comments: "edited here",
  });
});

test("recommendations and friends follow newest edit per field", () => {
  db.prepare(
    `INSERT INTO recommendations (id, profileId, title, notes, service, createdAt, updatedAt)
     VALUES ('rec-f', 'profile-1', 'Dark', 'n', 'Netflix', 1000, 1000)`,
  ).run();
  const context = { profileId: "profile-1" };
  const edit = (id: string, at: number, fields: Record<string, unknown>) =>
    applySyncOperation(
      {
        operationId: `op-${id}-${at}`,
        profileId: "profile-1",
        deviceId: "device-1",
        entityType: "recommendation",
        entityId: id,
        action: "update",
        payload: { id, updatedAt: at, ...fields },
        createdAt: at,
      },
      context,
    );
  assert.equal(edit("rec-f", 3000, { service: "Max" }).status, "applied");
  assert.equal(edit("rec-f", 2000, { notes: "from earlier" }).status, "applied");
  assert.equal(edit("rec-f", 2500, { service: "Hulu" }).status, "skipped");
  assert.deepEqual(
    db.prepare("SELECT notes, service FROM recommendations WHERE id = 'rec-f'").get(),
    {
      notes: "from earlier",
      service: "Max",
    },
  );
});

// The sent record is create-only like the received record.
test("sent creates apply once and other actions are refused", () => {
  const context = { profileId: "profile-1" };
  const create = (operationId: string, title: string) =>
    applySyncOperation(
      {
        operationId,
        profileId: "profile-1",
        deviceId: "device-1",
        entityType: "sent",
        entityId: "sent-1",
        action: "create",
        payload: {
          id: "sent-1",
          profileId: "profile-1",
          friendProfileId: "alice-profile",
          tmdbId: 95396,
          title,
          sentAt: 1782864000000,
        },
        createdAt: 1782864000000,
      },
      context,
    );

  assert.equal(create("op-sent-1", "Severance").status, "applied");
  create("op-sent-2", "Replayed");
  assert.deepEqual(
    db.prepare("SELECT title, friendProfileId, tmdbId, sentAt FROM sent_recommendations").all(),
    [
      {
        title: "Severance",
        friendProfileId: "alice-profile",
        tmdbId: 95396,
        sentAt: 1782864000000,
      },
    ],
  );

  const remove = applySyncOperation(
    {
      operationId: "op-sent-3",
      profileId: "profile-1",
      deviceId: "device-1",
      entityType: "sent",
      entityId: "sent-1",
      action: "delete",
      payload: { id: "sent-1" },
      createdAt: 1782864000001,
    },
    context,
  );
  assert.equal(remove.status, "skipped");
  assert.equal(
    (db.prepare("SELECT COUNT(*) AS count FROM sent_recommendations").get() as { count: number })
      .count,
    1,
  );
});

// Watched and Watch Later on two devices, neither having seen the other.
function insertShow(id: string, status: string, progressVersion: number) {
  db.prepare(
    `INSERT INTO shows (id, profileId, title, currentSeason, currentEpisode,
       progressVersion, status, createdAt, updatedAt)
     VALUES (?, 'profile-1', ?, 1, 3, ?, ?, 1000, 1000)`,
  ).run(id, id, progressVersion, status);
}

function pushShow(id: string, createdAt: number, fields: Record<string, unknown>) {
  return applySyncOperation(
    {
      operationId: `op-${id}-${createdAt}`,
      profileId: "profile-1",
      deviceId: "device-1",
      entityType: "show",
      entityId: id,
      action: "update",
      payload: { id, profileId: "profile-1", updatedAt: createdAt, ...fields },
      createdAt,
    },
    { profileId: "profile-1" },
  );
}

function storedShow(id: string) {
  return db
    .prepare("SELECT status, currentEpisode, progressVersion FROM shows WHERE id = ?")
    .get(id) as Record<string, unknown>;
}

const WATCHED = { currentSeason: 1, currentEpisode: 4, baseVersions: { progress: 1 } };

test("Watch Later made without seeing a Watched is refused", () => {
  insertShow("later-second", "watching", 1);
  assert.equal(pushShow("later-second", 2000, WATCHED).status, "applied");
  const later = pushShow("later-second", 3000, {
    status: "want-to-watch",
    baseVersions: { progress: 1 },
  });
  assert.equal(later.status, "skipped");
  assert.equal(later.reason, "stale show watch later");
  assert.deepEqual(storedShow("later-second"), {
    status: "watching",
    currentEpisode: 4,
    progressVersion: 2,
  });
});

test("a Watched made without seeing Watch Later wins, even when made before it", () => {
  insertShow("later-first", "watching", 1);
  const later = pushShow("later-first", 3000, {
    status: "want-to-watch",
    baseVersions: { progress: 1 },
  });
  assert.equal(later.status, "applied");
  assert.equal(storedShow("later-first").progressVersion, 1);
  // The device was watching it already, so it sends no status.
  const watched = pushShow("later-first", 2000, WATCHED);
  assert.equal(watched.status, "applied");
  assert.equal(watched.canonicalPayload?.status, "watching");
  assert.equal(storedShow("later-first").status, "watching");
});

test("Watch Later chosen after the Watched applies, and keeps the position", () => {
  insertShow("later-seen", "watching", 1);
  pushShow("later-seen", 2000, WATCHED);
  pushShow("later-seen", 3000, { status: "want-to-watch", baseVersions: { progress: 2 } });
  assert.deepEqual(storedShow("later-seen"), {
    status: "want-to-watch",
    currentEpisode: 4,
    progressVersion: 2,
  });
});

test("undoing the Watched that started a show puts it back in Want to Watch", () => {
  insertShow("undone", "want-to-watch", 1);
  pushShow("undone", 2000, { ...WATCHED, status: "watching" });
  assert.equal(storedShow("undone").status, "watching");
  pushShow("undone", 3000, {
    currentSeason: 1,
    currentEpisode: 3,
    status: "want-to-watch",
    baseVersions: { progress: 2 },
  });
  assert.equal(storedShow("undone").status, "want-to-watch");
});

// A phone's create carries its owner's profileId beside the friend's
// friendProfileId, which is null for a friend known only by name. Neither
// makes the owner their own friend.
test("a name-only friend created on a device stays name-only", () => {
  const result = applySyncOperation(
    {
      operationId: "op-contact-create",
      profileId: "profile-1",
      deviceId: "device-1",
      entityType: "contact",
      entityId: "contact-colin",
      action: "create",
      payload: {
        id: "contact-colin",
        profileId: "profile-1",
        name: "Colin",
        friendProfileId: null,
        updatedAt: 1782036000000,
      },
      createdAt: 1782036000000,
    },
    { profileId: "profile-1" },
  );

  assert.equal(result.status, "applied");
  assert.deepEqual(
    db.prepare("SELECT name, friendProfileId FROM contacts WHERE id = 'contact-colin'").get(),
    { name: "Colin", friendProfileId: null },
  );
});
