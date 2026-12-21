/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import { apiRouter } from "../apiRouter";
import crypto from "crypto";
import { db } from "../db";
import { authMiddleware, type AuthedRequest } from "../auth";
import { cleanupCachedImage } from "../imageCache";
import { storeFetchedDetails } from "../services/fetchedTitles";
import { fetchTitleDetailsWithProviders } from "../services/tmdb";
import { parseTitleDetails } from "../titleDetails";
import { combineTitleCopies, editsForKeptCopy, keptCopyOf } from "../services/titleCopies";
import type { RecommendationRow, ShowRow } from "../db/types";
import { recordServerSyncOperation } from "../services/syncLog";
import { recommendersOf, recordRecommender } from "../services/recommenders";
import { listRecommendations, showSyncPayload } from "../services/profileSnapshot";
import { fillRecommendationDetails } from "../services/recommendationDetails";
import { insertRecommendation, insertShow } from "../rowInserts";
import {
  fieldEditTimes,
  newerFields,
  recordFieldEdits,
  requestEditTime,
} from "../services/fieldEdits";
import {
  offerEditedDetails,
  RECOMMENDATION_SELECT,
  SHOW_SELECT,
  withoutTitleFields,
} from "../titles";
import { buildUpdateClause, RECOMMENDATION_UPDATABLE_COLUMNS } from "../updateClause";
import { readMediaType } from "../../src/lib/titleIdentity";

const router = apiRouter();

// How long accepting waits for TMDB. Shorter than the web app waits for an
// answer (`fetchWithAuth` in src/lib/api.ts).
const ACCEPT_TMDB_WAIT_MS = 3000;

router.get("/api/recommendations", authMiddleware, (req: AuthedRequest, res) => {
  res.json(listRecommendations(req.profileId));
});

// Fills in a recommendation's stored TMDB details, for a card that has
// none yet. The scheduled refresh keeps them current after that.
router.post("/api/recommendations/:id/details", authMiddleware, async (req: AuthedRequest, res) => {
  const activeProfileId = req.profileId || "default";
  const id = keptCopyOf(activeProfileId, "recommendation", req.params.id) ?? req.params.id;
  const rec = selectRecommendationForSync(id, activeProfileId);
  if (!rec) return res.status(404).json({ error: "Recommendation not found" });
  if (rec.tmdbId == null) return res.status(400).json({ error: "Recommendation has no TMDB id" });
  const tmdbData = await fillRecommendationDetails(rec.mediaType, rec.tmdbId);
  if (!tmdbData) return res.status(502).json({ error: "TMDB details unavailable" });
  res.json({ tmdbData });
});

router.post("/api/recommendations", authMiddleware, (req: AuthedRequest, res) => {
  const activeProfileId = req.profileId || "default";
  // Who recommended it is saved through PUT /api/recommenders.
  const { id: requestedId, title, notes, service, tmdbId, posterUrl } = req.body;
  const mediaType = readMediaType(req.body.mediaType);
  if (!mediaType) return res.status(400).json({ error: "mediaType must be tv or movie" });
  const id = typeof requestedId === "string" && requestedId ? requestedId : crypto.randomUUID();
  // The same create arriving again from an offline replay changes nothing.
  if (
    selectRecommendationForSync(id, activeProfileId) ||
    keptCopyOf(activeProfileId, "recommendation", id)
  ) {
    return res.json({ id, ...req.body, mediaType });
  }
  db.transaction(() => {
    insertRecommendation({
      id,
      profileId: activeProfileId,
      title,
      notes,
      service,
      mediaType,
      tmdbId: tmdbId || null,
      posterUrl: posterUrl || null,
    });
    const row = selectRecommendationForSync(id, activeProfileId);
    if (row) {
      recordServerSyncOperation({
        profileId: activeProfileId,
        entityType: "recommendation",
        entityId: id,
        action: "create",
        payload: withoutTitleFields(row),
        createdAt: row.updatedAt,
        requestMethod: req.method,
        requestUrl: req.originalUrl,
      });
    }
    combineTitleCopies(activeProfileId);
  })();
  res.json({ id, ...req.body, mediaType });
});

// An edit of a recommendation, with its title's details when it names one
// (Find on TMDB). One replayed from the offline queue keeps only the fields
// nobody has edited since, as PATCH /api/shows/:id does.
router.patch("/api/recommendations/:id", authMiddleware, (req: AuthedRequest, res) => {
  const activeProfileId = req.profileId || "default";
  let { id } = req.params;
  let body = (req.body ?? {}) as Record<string, unknown>;
  if (body.title !== undefined && (typeof body.title !== "string" || !body.title.trim())) {
    return res.status(400).json({ error: "title must be text" });
  }
  if (body.tmdbId != null && !(Number.isSafeInteger(body.tmdbId) && Number(body.tmdbId) > 0)) {
    return res.status(400).json({ error: "tmdbId must be a TMDB id" });
  }
  const keptId = keptCopyOf(activeProfileId, "recommendation", id);
  if (keptId) {
    const { edits } = editsForKeptCopy(activeProfileId, "recommendation", keptId, body);
    if (!edits) return res.json({ success: true });
    body = edits;
    id = keptId;
  }
  if (!selectRecommendationForSync(id, activeProfileId)) {
    return res.status(404).json({ error: "Recommendation not found" });
  }
  const { editedAt, replayed } = requestEditTime(req);
  const updates = Object.fromEntries(
    Object.entries(body).filter(([field]) => RECOMMENDATION_UPDATABLE_COLUMNS.has(field)),
  );
  const kept = replayed
    ? newerFields(updates, fieldEditTimes(activeProfileId, "recommendation", id), editedAt)
    : updates;
  const built = buildUpdateClause(RECOMMENDATION_UPDATABLE_COLUMNS, kept);
  if (!built) return res.json({ success: true, status: "no updates" });
  db.transaction(() => {
    db.prepare(
      `UPDATE recommendations SET ${built.setClause}, updatedAt = MAX(COALESCE(updatedAt, 0), ?) WHERE id = ? AND profileId = ?`,
    ).run(...built.values, editedAt, id, activeProfileId);
    recordFieldEdits(activeProfileId, "recommendation", id, Object.keys(kept), editedAt);
    offerEditedDetails("recommendations", id, activeProfileId, body);
    const row = selectRecommendationForSync(id, activeProfileId)!;
    recordServerSyncOperation({
      profileId: activeProfileId,
      entityType: "recommendation",
      entityId: id,
      action: "update",
      payload: withoutTitleFields(row),
      createdAt: row.updatedAt,
      requestMethod: req.method,
      requestUrl: req.originalUrl,
    });
    if (body.tmdbId !== undefined) combineTitleCopies(activeProfileId);
  })();
  res.json({ success: true });
});

router.delete("/api/recommendations/:id", authMiddleware, (req: AuthedRequest, res) => {
  const activeProfileId = req.profileId || "default";
  const rec = selectRecommendationForSync(req.params.id, activeProfileId);
  db.transaction(() => {
    const result = db
      .prepare("DELETE FROM recommendations WHERE id = ? AND profileId = ?")
      .run(req.params.id, activeProfileId);
    if (rec && result.changes > 0) {
      recordServerSyncOperation({
        profileId: activeProfileId,
        entityType: "recommendation",
        entityId: req.params.id,
        action: "delete",
        payload: {
          id: req.params.id,
          profileId: activeProfileId,
          updatedAt: Date.now(),
        },
        requestMethod: req.method,
        requestUrl: req.originalUrl,
      });
    }
  })();
  if (rec && rec.posterUrl) cleanupCachedImage(rec.posterUrl);
  res.json({ success: true });
});

// Promote a recommendation to a real show. Looks up TMDB metadata
// for the row if a tmdbId is set, copies into shows with the
// recommendation's notes as the show's notes, copies its recommender
// rows to the show, and removes the rec.
//
// The show's service is the one the client sends (`service`): which of
// this profile's sources it will be watched on, picked as Add Show picks
// one. The recommendation's own service is where the recommender watches
// it, so it is never copied, and nothing is added to Sources. A movie has
// no service (architecture.md → Titles: TV and movies).
//
// The show's id comes from the client (`id`), as with POST /api/shows, so
// the client can list the show before the server answers, offline too.
router.post("/api/recommendations/:id/accept", authMiddleware, async (req: AuthedRequest, res) => {
  const activeProfileId = req.profileId || "default";
  const recId = keptCopyOf(activeProfileId, "recommendation", req.params.id) ?? req.params.id;
  const requestedId = req.body?.id;
  const newShowId =
    typeof requestedId === "string" && requestedId ? requestedId : crypto.randomUUID();
  // The same accept arriving again, from an offline replay whose first send
  // the server applied but never answered, finds its show made (and the
  // recommendation gone), and is answered as before. It is asked again after
  // the TMDB lookup, since the first send may finish while this one waits.
  const alreadyMade = () =>
    newShowId === requestedId &&
    (db
      .prepare("SELECT 1 FROM shows WHERE id = ? AND profileId = ?")
      .get(newShowId, activeProfileId) ||
      keptCopyOf(activeProfileId, "show", newShowId));
  if (alreadyMade()) return res.json({ success: true, showId: newShowId });
  const rec = selectRecommendationForSync(recId, activeProfileId);
  if (!rec) return res.status(404).json({ error: "Recommendation not found" });
  const requestedService = typeof req.body?.service === "string" ? req.body.service.trim() : "";
  const service = rec.mediaType === "movie" || !requestedService ? null : requestedService;

  // Fresh details come with a show's episode dates, which a recommendation's
  // lack; those it has are the fallback when TMDB can't be reached in time,
  // and the next refresh then fetches the dates.
  const fresh = rec.tmdbId
    ? await Promise.race([
        fetchTitleDetailsWithProviders(rec.mediaType, rec.tmdbId, parseTitleDetails(rec.tmdbData)),
        new Promise<null>((resolve) => setTimeout(resolve, ACCEPT_TMDB_WAIT_MS, null)),
      ])
    : null;
  // The re-check and the writes commit together, so a failure partway can't
  // leave the show made without the recommendation's delete, or its
  // recommenders deleted with the recommendation before they reach the show.
  db.transaction(() => {
    if (alreadyMade()) return;
    if (fresh && rec.tmdbId) storeFetchedDetails(rec.mediaType, rec.tmdbId, fresh);

    insertShow({
      id: newShowId,
      profileId: activeProfileId,
      title: rec.title,
      service,
      mediaType: rec.mediaType,
      tmdbId: rec.tmdbId || null,
      status: "want-to-watch",
      // Already the title's, unless the recommendation was deleted while TMDB
      // answered and took the title with it.
      posterUrl: rec.posterUrl,
      tmdbData: fresh ? JSON.stringify(fresh) : rec.tmdbData,
      comments: rec.notes?.trim() ? rec.notes : null,
    });

    // Read before the delete, which takes them with the recommendation.
    const recommenders = recommendersOf(activeProfileId, "recommendation", recId);
    db.prepare("DELETE FROM recommendations WHERE id = ? AND profileId = ?").run(
      recId,
      activeProfileId,
    );
    const show = db
      .prepare(`${SHOW_SELECT} WHERE shows.id = ? AND shows.profileId = ?`)
      .get(newShowId, activeProfileId) as ShowRow | undefined;
    if (show) {
      recordServerSyncOperation({
        profileId: activeProfileId,
        entityType: "show",
        entityId: newShowId,
        action: "create",
        payload: showSyncPayload(show),
        createdAt: show.updatedAt,
        requestMethod: req.method,
        requestUrl: req.originalUrl,
      });
    }
    // The show keeps who recommended it, logged after the show's create so
    // a device pulls the show first.
    for (const recommender of recommenders) {
      recordRecommender({
        profileId: activeProfileId,
        parentKind: "show",
        parentId: newShowId,
        contactId: recommender.contactId,
        name: recommender.name,
        requestMethod: req.method,
        requestUrl: req.originalUrl,
      });
    }
    recordServerSyncOperation({
      profileId: activeProfileId,
      entityType: "recommendation",
      entityId: recId,
      action: "delete",
      payload: {
        id: recId,
        profileId: activeProfileId,
        updatedAt: Date.now(),
      },
      requestMethod: req.method,
      requestUrl: req.originalUrl,
    });

    // The title may have been added on another device meanwhile.
    combineTitleCopies(activeProfileId);
  })();

  res.json({ success: true, showId: newShowId });
});

export default router;

function selectRecommendationForSync(id: string, profileId: string): RecommendationRow | null {
  return (
    (db
      .prepare(
        `${RECOMMENDATION_SELECT} WHERE recommendations.id = ? AND recommendations.profileId = ?`,
      )
      .get(id, profileId) as RecommendationRow | undefined) ?? null
  );
}
