/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// CRUD for the sources table. Every read/write here is scoped by
// `getSourceScopeId(accountId, profileId)` rather than the raw
// profileId on the request — see `server/sourceScope.ts`. When the
// account has household-mode enabled the scope id resolves to the
// `__household__` sentinel, otherwise it's the active profile id.
// All the queries keep the same `WHERE profileId = ?` shape; they
// just receive the scoped value.

import { apiRouter } from "../apiRouter";
import crypto from "crypto";
import { db } from "../db";
import { authMiddleware, type AuthedRequest } from "../auth";
import {
  buildUpdateClause,
  SOURCE_UPDATABLE_COLUMNS,
  sqlExpression,
  type SqlExpression,
} from "../updateClause";
import type { SourceRow } from "../db/types";
import { normalizeSourceLinks, validateSourceLinks } from "../sourceRelations";
import { getSourceScopeId } from "../sourceScope";
import { recordServerSyncOperation } from "../services/syncLog";
import { listSources } from "../services/profileSnapshot";
import { findInvalidTimestampField } from "../timestamps";
import {
  changedSourceGroups,
  readSourceBaseVersions,
  SOURCE_VERSION_GROUPS,
  STALE_SOURCE_VERSION,
  staleSourceGroup,
  withoutSourceChangesAlreadyMade,
} from "../../src/lib/sourceVersions";

const router = apiRouter();

router.get("/api/sources", authMiddleware, (req: AuthedRequest, res) => {
  try {
    res.json(listSources(req.accountId, req.profileId));
  } catch (e) {
    res.status(500).json({ error: e instanceof Error ? e.message : String(e) });
  }
});

router.post("/api/sources", authMiddleware, (req: AuthedRequest, res) => {
  const incoming = normalizeSourceLinks(req.body ?? {});
  const {
    id: requestedId,
    name,
    type,
    isActive,
    networkName,
    aliasForSourceId,
    providedBySourceId,
  } = incoming;

  try {
    const accountId = req.accountId || "local";
    const activeProfileId = req.profileId || "";
    const scopeId = getSourceScopeId(accountId, req.profileId);
    const trimmedName = String(name || "").trim();
    if (!trimmedName) return res.status(400).json({ error: "Source name is required." });

    // The same create arriving again from an offline replay is answered with
    // the row it made, rather than refused for its own name.
    const id = typeof requestedId === "string" && requestedId ? requestedId : crypto.randomUUID();
    const created = selectSourceForSync(id, scopeId);
    if (created) {
      const { userId: _userId, profileId: _profileId, updatedAt: _updatedAt, ...source } = created;
      return res.json(source);
    }

    const existing = db
      .prepare("SELECT id FROM sources WHERE profileId = ? AND match_key(name) = match_key(?)")
      .get(scopeId, trimmedName);
    if (existing) {
      return res.status(400).json({ error: `Source \"${trimmedName}\" already exists.` });
    }

    const allSources = db
      .prepare("SELECT * FROM sources WHERE profileId = ?")
      .all(scopeId) as SourceRow[];
    const validationError = validateSourceLinks(
      id,
      [
        ...allSources,
        {
          id,
          userId: accountId,
          profileId: scopeId,
          name: trimmedName,
          type,
          isActive: isActive ?? 1,
          networkName: networkName || null,
          aliasForSourceId: aliasForSourceId || null,
          providedBySourceId: aliasForSourceId ? null : providedBySourceId || null,
          suspendedAt: null,
          detailsVersion: 1,
          availabilityVersion: 1,
          relationshipVersion: 1,
          updatedAt: Date.now(),
        },
      ],
      { aliasForSourceId, providedBySourceId },
    );
    if (validationError) return res.status(400).json({ error: validationError });

    db.prepare(
      "INSERT INTO sources (id, userId, profileId, name, type, isActive, networkName, aliasForSourceId, providedBySourceId, suspendedAt) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
    ).run(
      id,
      accountId,
      scopeId,
      trimmedName,
      type,
      isActive ?? 1,
      networkName || null,
      aliasForSourceId || null,
      aliasForSourceId ? null : providedBySourceId || null,
      null,
    );
    const row = selectSourceForSync(id, scopeId);
    if (row) {
      recordServerSyncOperation({
        accountId,
        profileId: activeProfileId,
        entityType: "source",
        entityId: id,
        action: "create",
        payload: sourceSyncPayload(row),
        createdAt: row.updatedAt,
        requestMethod: req.method,
        requestUrl: req.originalUrl,
      });
    }
    res.json({
      id,
      name: trimmedName,
      type,
      isActive: isActive ?? 1,
      networkName: networkName || null,
      aliasForSourceId: aliasForSourceId || null,
      providedBySourceId: aliasForSourceId ? null : providedBySourceId || null,
      suspendedAt: null,
      detailsVersion: 1,
      availabilityVersion: 1,
      relationshipVersion: 1,
    });
  } catch (e) {
    res.status(500).json({ error: e instanceof Error ? e.message : String(e) });
  }
});

router.patch("/api/sources/:id", authMiddleware, (req: AuthedRequest, res) => {
  const { id } = req.params;
  const invalidTimestamp = findInvalidTimestampField(req.body ?? {});
  if (invalidTimestamp) {
    return res.status(400).json({ error: `${invalidTimestamp} must be epoch milliseconds` });
  }
  // The server owns the versions; clients send the ones they last saw as
  // baseVersions instead (src/lib/sourceVersions.ts).
  const {
    baseVersions,
    detailsVersion: _detailsVersion,
    availabilityVersion: _availabilityVersion,
    relationshipVersion: _relationshipVersion,
    ...body
  } = req.body ?? {};
  let updates: Record<string, any> = normalizeSourceLinks(body);
  const keys = Object.keys(updates);
  if (keys.length === 0) return res.json({ status: "no updates" });

  const scopeId = getSourceScopeId(req.accountId, req.profileId);
  const activeProfileId = req.profileId || "";

  if (updates.name !== undefined) {
    const name = typeof updates.name === "string" ? updates.name.trim() : "";
    if (!name) return res.status(400).json({ error: "Source name is required." });
    const existing = db
      .prepare(
        "SELECT id FROM sources WHERE profileId = ? AND match_key(name) = match_key(?) AND id != ?",
      )
      .get(scopeId, name, id);
    if (existing) {
      return res.status(400).json({ error: `Source \"${name}\" already exists.` });
    }
    updates.name = name;
  }

  try {
    const current = selectSourceForSync(id, scopeId);
    const base = readSourceBaseVersions(baseVersions);
    updates = withoutSourceChangesAlreadyMade(updates, base, current);
    const staleGroup = staleSourceGroup(updates, base, current);
    if (staleGroup) {
      return res.status(409).json({ error: STALE_SOURCE_VERSION[staleGroup], source: current });
    }
    // The page puts the row it gets back on screen, since its own guess at
    // the versions is wrong for a change the source already held.
    if (Object.keys(updates).length === 0) return res.json({ status: "updated", source: current });

    const allSources = db
      .prepare("SELECT * FROM sources WHERE profileId = ?")
      .all(scopeId) as SourceRow[];
    const validationError = validateSourceLinks(id, allSources, updates);
    if (validationError) return res.status(400).json({ error: validationError });

    for (const group of changedSourceGroups(updates)) {
      const column = SOURCE_VERSION_GROUPS[group].column;
      updates[column] = sqlIncrement(column);
    }

    const built = buildUpdateClause(SOURCE_UPDATABLE_COLUMNS, updates);
    if (!built) return res.json({ status: "no updates" });
    const stmt = db.prepare(
      `UPDATE sources SET ${built.setClause}, updatedAt = ? WHERE id = ? AND profileId = ?`,
    );
    const result = stmt.run(...built.values, Date.now(), id, scopeId);
    const row = selectSourceForSync(id, scopeId);
    if (result.changes > 0) {
      if (row) {
        recordServerSyncOperation({
          accountId: req.accountId || "local",
          profileId: activeProfileId,
          entityType: "source",
          entityId: id,
          action: "update",
          payload: sourceSyncPayload(row),
          createdAt: row.updatedAt,
          requestMethod: req.method,
          requestUrl: req.originalUrl,
        });
      }
    }
    res.json({ status: "updated", source: row });
  } catch (e) {
    res.status(500).json({ error: e instanceof Error ? e.message : String(e) });
  }
});

router.delete("/api/sources/:id", authMiddleware, (req: AuthedRequest, res) => {
  const { id } = req.params;
  try {
    const scopeId = getSourceScopeId(req.accountId, req.profileId);
    const activeProfileId = req.profileId || "";
    const row = selectSourceForSync(id, scopeId);
    const result = db.transaction(() => {
      db.prepare(
        "UPDATE sources SET aliasForSourceId = NULL, updatedAt = ? WHERE profileId = ? AND aliasForSourceId = ?",
      ).run(Date.now(), scopeId, id);
      db.prepare(
        "UPDATE sources SET providedBySourceId = NULL, updatedAt = ? WHERE profileId = ? AND providedBySourceId = ?",
      ).run(Date.now(), scopeId, id);

      return db.prepare("DELETE FROM sources WHERE id = ? AND profileId = ?").run(id, scopeId);
    })();

    if (row && result.changes > 0) {
      recordServerSyncOperation({
        accountId: req.accountId || "local",
        profileId: activeProfileId,
        entityType: "source",
        entityId: id,
        action: "delete",
        payload: {
          id,
          profileId: scopeId,
          updatedAt: Date.now(),
        },
        tombstoneProfileId: scopeId,
        requestMethod: req.method,
        requestUrl: req.originalUrl,
      });
    }

    res.json({ status: "deleted", changes: result.changes });
  } catch (e) {
    res.status(500).json({ error: e instanceof Error ? e.message : String(e) });
  }
});

export default router;

function sqlIncrement(column: string): SqlExpression {
  return sqlExpression(`${column} + 1`);
}

function selectSourceForSync(id: string, profileId: string): SourceRow | null {
  return (
    (db.prepare("SELECT * FROM sources WHERE id = ? AND profileId = ?").get(id, profileId) as
      SourceRow | undefined) ?? null
  );
}

function sourceSyncPayload(row: SourceRow): Record<string, unknown> {
  return {
    ...row,
    isActive: row.isActive === 1,
  };
}
