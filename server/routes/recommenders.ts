/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// The web app's reads and edits of recommender rows
// (src/lib/recommenders.ts). The "Recommended by" field saves a parent's
// whole list, and the server works out which rows to add and remove, so a
// save queued offline still means "these people" when it is replayed.

import { apiRouter } from "../apiRouter";
import { db } from "../db";
import { authMiddleware, type AuthedRequest } from "../auth";
import { isRecommenderParentKind } from "../../src/lib/recommenders";
import { listRecommenders } from "../services/profileSnapshot";
import { keptCopyOf } from "../services/titleCopies";
import {
  recordRecommender,
  recommendersOf,
  relinkRecommenders,
  setRecommenders,
  type RecommenderEntry,
} from "../services/recommenders";

const router = apiRouter();

router.get("/api/recommenders", authMiddleware, (req: AuthedRequest, res) => {
  res.json(listRecommenders(req.profileId));
});

function readEntries(value: unknown): RecommenderEntry[] | null {
  if (!Array.isArray(value)) return null;
  const entries: RecommenderEntry[] = [];
  for (const item of value) {
    if (!item || typeof item !== "object") return null;
    const { contactId, name } = item as Record<string, unknown>;
    if (typeof name !== "string") return null;
    if (contactId != null && typeof contactId !== "string") return null;
    entries.push({ contactId: contactId || null, name });
  }
  return entries;
}

// Body: `{ recommenders: [{ contactId, name }] }`, the parent's whole list.
router.put("/api/recommenders/:parentKind/:parentId", authMiddleware, (req: AuthedRequest, res) => {
  const { parentKind, parentId } = req.params;
  if (!isRecommenderParentKind(parentKind)) {
    return res.status(400).json({ error: "parentKind must be show or recommendation" });
  }
  const entries = readEntries(req.body?.recommenders);
  if (!entries) {
    return res.status(400).json({ error: "recommenders must be a list of { contactId, name }" });
  }
  const profileId = req.profileId || "default";
  // The list is of the copy that was combined, so its people are added and
  // none of the kept copy's are removed.
  const keptId = keptCopyOf(profileId, parentKind, parentId);
  if (keptId) {
    const change = { profileId, requestMethod: req.method, requestUrl: req.originalUrl };
    db.transaction(() => {
      for (const entry of entries) {
        recordRecommender({ ...change, parentKind, parentId: keptId, ...entry });
      }
    })();
    return res.json(recommendersOf(profileId, parentKind, keptId));
  }
  const table = parentKind === "show" ? "shows" : "recommendations";
  if (
    !db.prepare(`SELECT 1 FROM ${table} WHERE id = ? AND profileId = ?`).get(parentId, profileId)
  ) {
    return res.status(404).json({ error: `${parentKind} not found` });
  }
  const rows = db.transaction(() =>
    setRecommenders(
      {
        profileId,
        requestMethod: req.method,
        requestUrl: req.originalUrl,
      },
      parentKind,
      parentId,
      entries,
    ),
  )();
  res.json(rows);
});

// Body: `{ ids, contactId }`. Links the rows to the friend, or with a null
// contactId keeps each as the name it shows.
router.post("/api/recommenders/relink", authMiddleware, (req: AuthedRequest, res) => {
  const { ids, contactId } = req.body ?? {};
  if (!Array.isArray(ids) || !ids.every((id) => typeof id === "string")) {
    return res.status(400).json({ error: "ids must be a list of recommender ids" });
  }
  if (contactId != null && typeof contactId !== "string") {
    return res.status(400).json({ error: "contactId must be a friend's id or null" });
  }
  const profileId = req.profileId || "default";
  if (
    contactId &&
    !db.prepare("SELECT 1 FROM contacts WHERE id = ? AND profileId = ?").get(contactId, profileId)
  ) {
    return res.status(404).json({ error: "Friend not found" });
  }
  const rows = db.transaction(() =>
    relinkRecommenders(
      {
        profileId,
        requestMethod: req.method,
        requestUrl: req.originalUrl,
      },
      ids,
      contactId || null,
    ),
  )();
  res.json(rows);
});

export default router;
