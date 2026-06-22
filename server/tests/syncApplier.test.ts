import assert from "node:assert/strict";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import test from "node:test";

process.env.AUTHORIZATION_REQUIRED = "false";

const tempDir = fs.mkdtempSync(path.join(os.tmpdir(), "mytv-sync-applier-"));
process.env.DB_NAME = path.join(tempDir, "test.db");

const { db } = await import("../db");
const { applySyncOperation } = await import("../services/syncApplier");

test.after(() => {
  db.close();
  fs.rmSync(tempDir, { recursive: true, force: true });
});

test.beforeEach(() => {
  db.exec("DELETE FROM recommendations; DELETE FROM contacts;");
});

test("applies newer recommendation updates with editable fields", () => {
  db.prepare(`
    INSERT INTO recommendations (id, userId, profileId, title, recommender, notes, service, tmdbId, posterUrl, createdAt, updatedAt)
    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
  `).run(
    "rec-1",
    "local",
    "profile-1",
    "Original title",
    "Original recommender",
    "Original notes",
    "Original service",
    101,
    "/poster-old.jpg",
    "2026-06-21T10:00:00.000Z",
    "2026-06-21T10:00:00.000Z",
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
        recommender: "Updated recommender",
        notes: "Updated notes",
        service: "Updated service",
        tmdbId: 202,
        posterUrl: "/poster-new.jpg",
        updatedAt: "2026-06-21T12:00:00.000Z",
      },
      createdAt: "2026-06-21T12:00:00.000Z",
    },
    {
      accountId: "local",
      profileId: "profile-1",
    },
  );

  assert.equal(result.status, "applied");
  const row = db.prepare("SELECT * FROM recommendations WHERE id = ? AND profileId = ?").get("rec-1", "profile-1") as Record<string, unknown> | undefined;
  assert.ok(row);
  assert.equal(row?.title, "Updated title");
  assert.equal(row?.recommender, "Updated recommender");
  assert.equal(row?.notes, "Updated notes");
  assert.equal(row?.service, "Updated service");
  assert.equal(row?.tmdbId, 202);
  assert.equal(row?.posterUrl, "/poster-new.jpg");
  assert.equal(row?.updatedAt, "2026-06-21T12:00:00.000Z");
});

test("skips stale contact updates and preserves newer local data", () => {
  db.prepare(`
    INSERT INTO contacts (id, userId, profileId, name, friendProfileId, secret, updatedAt)
    VALUES (?, ?, ?, ?, ?, ?, ?)
  `).run(
    "contact-1",
    "local",
    "profile-1",
    "Local name",
    "friend-local",
    "secret-local",
    "2026-06-21T12:00:00.000Z",
  );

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
        secret: "secret-remote",
        updatedAt: "2026-06-21T10:00:00.000Z",
      },
      createdAt: "2026-06-21T10:00:00.000Z",
    },
    {
      accountId: "local",
      profileId: "profile-1",
    },
  );

  assert.equal(result.status, "skipped");
  assert.equal(result.reason, "stale contact update");
  const row = db.prepare("SELECT * FROM contacts WHERE id = ? AND profileId = ?").get("contact-1", "profile-1") as Record<string, unknown> | undefined;
  assert.ok(row);
  assert.equal(row?.name, "Local name");
  assert.equal(row?.friendProfileId, "friend-local");
  assert.equal(row?.secret, "secret-local");
  assert.equal(row?.updatedAt, "2026-06-21T12:00:00.000Z");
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
        updatedAt: "2026-06-21T09:00:00.000Z",
      },
      createdAt: "2026-06-21T09:00:00.000Z",
    },
    {
      accountId: "local",
      profileId: "profile-1",
    },
  );

  assert.equal(createResult.status, "applied");
  let row = db.prepare("SELECT * FROM recommendations WHERE id = ? AND profileId = ?").get("rec-round-trip", "profile-1") as Record<string, unknown> | undefined;
  assert.ok(row);
  assert.equal(row?.title, "Created title");
  assert.equal(row?.updatedAt, "2026-06-21T09:00:00.000Z");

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
        updatedAt: "2026-06-21T11:00:00.000Z",
      },
      createdAt: "2026-06-21T11:00:00.000Z",
    },
    {
      accountId: "local",
      profileId: "profile-1",
    },
  );

  assert.equal(updateResult.status, "applied");
  row = db.prepare("SELECT * FROM recommendations WHERE id = ? AND profileId = ?").get("rec-round-trip", "profile-1") as Record<string, unknown> | undefined;
  assert.ok(row);
  assert.equal(row?.title, "Updated title");
  assert.equal(row?.notes, "Updated notes");
  assert.equal(row?.service, "Created service");
  assert.equal(row?.updatedAt, "2026-06-21T11:00:00.000Z");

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
      createdAt: "2026-06-21T12:00:00.000Z",
    },
    {
      accountId: "local",
      profileId: "profile-1",
    },
  );

  assert.equal(deleteResult.status, "applied");
  row = db.prepare("SELECT * FROM recommendations WHERE id = ? AND profileId = ?").get("rec-round-trip", "profile-1") as Record<string, unknown> | undefined;
  assert.equal(row, undefined);
});