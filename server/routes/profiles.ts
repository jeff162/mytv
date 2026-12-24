/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import { apiRouter } from "../apiRouter";
import crypto from "crypto";
import { compactDatabase, db } from "../db";
import type { ParamsRequest } from "../auth";
import { cleanupCachedImage } from "../imageCache";
import {
  fieldEditTimes,
  newerFields,
  recordFieldEdits,
  requestEditTime,
} from "../services/fieldEdits";
import { buildUpdateClause, PROFILE_UPDATABLE_COLUMNS } from "../updateClause";
import type { ProfileRow } from "../db/types";
import { deleteProfileRows } from "../services/profileDeletion";
import { profilePosterUrls } from "../titles";
import { recordServerSyncOperation } from "../services/syncLog";
import {
  insertProfile,
  PUBLIC_PROFILE_COLUMNS,
  readPictureFields,
  readSearchForMatches,
} from "../services/profileCreation";
import { profileDevices, setProfileOwner } from "../services/profileOwner";
import {
  applyHouseholdSourcesChange,
  compareWithHousehold,
  dropHouseholdSourcesIfUnused,
  householdSourcesInUse,
  ownSourceCount,
  readHouseholdSourcesChange,
} from "../services/householdSources";

const router = apiRouter();

// A profile row's changed columns as a sync operation carries them: the
// settings as true or false, as a device sends them.
function syncPayload(changes: Record<string, unknown>): Record<string, unknown> {
  return Object.fromEntries(
    Object.entries(changes).map(([key, value]) => [
      key,
      key === "searchForMatches" ? value === 1 : value,
    ]),
  );
}

router.get("/api/profiles", (req: ParamsRequest, res) => {
  const profiles = db
    .prepare(`SELECT ${PUBLIC_PROFILE_COLUMNS} FROM profiles ORDER BY name ASC`)
    .all();
  res.json(profiles);
});

router.post("/api/profiles", (req: ParamsRequest, res) => {
  // The same create arriving again from an offline replay changes nothing.
  const requestedId = (req.body ?? {}).id;
  if (typeof requestedId === "string" && requestedId) {
    const existing = db
      .prepare(`SELECT ${PUBLIC_PROFILE_COLUMNS} FROM profiles WHERE id = ?`)
      .get(requestedId);
    if (existing) return res.json(existing);
  }
  const result = insertProfile(req.body ?? {});
  if (!result.ok) return res.status(400).json({ error: result.error });
  res.json(result.profile);
});

router.patch("/api/profiles/:id", (req: ParamsRequest, res) => {
  const body = (req.body ?? {}) as Record<string, unknown>;
  const { id } = req.params;

  const profile = db.prepare("SELECT id FROM profiles WHERE id = ?").get(id);
  if (!profile) {
    return res.status(403).json({ error: "Forbidden" });
  }

  const picture = readPictureFields(body);
  if (!picture.ok) return res.status(400).json({ error: picture.error });
  const searchForMatches = readSearchForMatches(body);
  if (!searchForMatches.ok) return res.status(400).json({ error: searchForMatches.error });

  const changes: Record<string, unknown> = {};
  if (body.name !== undefined) {
    if (typeof body.name !== "string" || !body.name.trim()) {
      return res.status(400).json({ error: "Profile name is required." });
    }
    changes.name = body.name.trim();
  }
  if (picture.initials !== undefined) changes.initials = picture.initials;
  if (picture.color !== undefined) changes.color = picture.color;
  if (searchForMatches.value !== undefined) changes.searchForMatches = searchForMatches.value;

  if (Object.keys(changes).length === 0) {
    return res.status(400).json({ error: "No fields to update" });
  }
  // Devices edit these fields offline and sync them, newest edit winning
  // field by field (services/syncApplier.ts), so this edit counts as one.
  // One replayed from the web's offline queue keeps only the fields nobody
  // has edited since.
  const { editedAt, replayed } = requestEditTime(req);
  const kept = replayed
    ? newerFields(changes, fieldEditTimes(id, "profile", id), editedAt)
    : changes;
  const built = buildUpdateClause(PROFILE_UPDATABLE_COLUMNS, kept);
  if (built) {
    db.transaction(() => {
      db.prepare(`UPDATE profiles SET ${built.setClause} WHERE id = ?`).run(...built.values, id);
      recordFieldEdits(id, "profile", id, Object.keys(kept), editedAt);
      // Logged as a device's edit would be, so the profile's devices pull it.
      recordServerSyncOperation({
        profileId: id,
        entityType: "profile",
        entityId: id,
        action: "update",
        payload: { id, ...syncPayload(kept), updatedAt: editedAt },
        createdAt: editedAt,
      });
    })();
  }

  const updated = db.prepare(`SELECT ${PUBLIC_PROFILE_COLUMNS} FROM profiles WHERE id = ?`).get(id);
  res.json(updated);
});

// Which source list the profile uses, with what the join and leave
// confirmations tell its user: when it joined, how many sources its own
// list holds and how that list compares with the household's, and whether
// another profile uses the household list.
router.get("/api/profiles/:id/household-sources", (req: ParamsRequest, res) => {
  const profile = db
    .prepare("SELECT useHouseholdSources, householdJoinedAt FROM profiles WHERE id = ?")
    .get(req.params.id) as
    Pick<ProfileRow, "useHouseholdSources" | "householdJoinedAt"> | undefined;
  if (!profile) return res.status(404).json({ error: "Profile not found." });
  res.json({
    ...profile,
    ownSourceCount: ownSourceCount(req.params.id),
    ...compareWithHousehold(req.params.id),
    householdInUse: householdSourcesInUse(req.params.id),
  });
});

// Joins or leaves the household source list. The body is the setting
// (`useHouseholdSources`) and, to leave, what to do with the profile's own
// list (`householdLeave`: "restore" or "copy").
router.put("/api/profiles/:id/household-sources", (req: ParamsRequest, res) => {
  const { id } = req.params;
  const exists = db.prepare("SELECT id FROM profiles WHERE id = ?").get(id);
  if (!exists) return res.status(404).json({ error: "Profile not found." });
  const change = readHouseholdSourcesChange((req.body ?? {}) as Record<string, unknown>);
  if (!change) return res.status(400).json({ error: "useHouseholdSources is required." });
  if ("error" in change) return res.status(400).json({ error: change.error });

  const editedAt = Date.now();
  const result = db.transaction(() => {
    const applied = applyHouseholdSourcesChange(id, change, editedAt);
    // Logged as a device's join or leave would be, so the profile's devices
    // pull it and switch lists.
    if (applied.ok && !applied.stale) {
      recordServerSyncOperation({
        profileId: id,
        entityType: "profile",
        entityId: id,
        action: "update",
        payload: {
          id,
          useHouseholdSources: change.useHouseholdSources,
          householdLeave: change.householdLeave,
          updatedAt: editedAt,
        },
        createdAt: editedAt,
      });
    }
    return applied;
  })();
  if (!result.ok) return res.status(400).json({ error: result.error });
  res.json(db.prepare(`SELECT ${PUBLIC_PROFILE_COLUMNS} FROM profiles WHERE id = ?`).get(id));
});

// The devices the profile can be given to (services/profileOwner.ts).
router.get("/api/profiles/:id/devices", (req: ParamsRequest, res) => {
  const exists = db.prepare("SELECT 1 FROM profiles WHERE id = ?").get(req.params.id);
  if (!exists) return res.status(404).json({ error: "Profile not found." });
  res.json(profileDevices(req.params.id));
});

// Gives the profile to a device (`deviceId`), or leaves it unowned (`deviceId`
// null).
router.put("/api/profiles/:id/owner", (req: ParamsRequest, res) => {
  const { deviceId } = (req.body ?? {}) as Record<string, unknown>;
  if (deviceId !== null && (typeof deviceId !== "string" || !deviceId)) {
    return res.status(400).json({ error: "deviceId must be a device's id or null." });
  }
  const result = setProfileOwner(req.params.id, deviceId);
  if (!result.ok) return res.status(result.status).json({ error: result.error });
  res.json(result.profile);
});

router.delete("/api/profiles/:id", (req: ParamsRequest, res) => {
  const { id } = req.params;
  const profile = db.prepare("SELECT id FROM profiles WHERE id = ?").get(id);
  if (!profile) {
    return res.status(403).json({ error: "Forbidden" });
  }

  const imagesToClean = profilePosterUrls(id);

  db.transaction(() => {
    deleteProfileRows(id);
    dropHouseholdSourcesIfUnused();
  })();
  compactDatabase();
  imagesToClean.forEach(cleanupCachedImage);

  res.json({ success: true });
});

export default router;
