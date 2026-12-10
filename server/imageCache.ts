/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Local image cache used by the `/api/image-proxy` route.
//
// TMDB posters are fetched once and stored under
// `<repo>/cache/<md5(url)>.<ext>`. Anything that points at an
// `/api/image-proxy?url=...` URL is treated as a reference into
// that cache; deleting the referencing row should free the file.
// This module owns:
//   - the cache directory (created on first import)
//   - `cleanupCachedImage(url)` — drop a file if no row still
//     references it (called after a row is deleted)
//   - `runCacheSweep()` — removes orphans, shortly after startup and then
//     daily (`startCacheSweeps`). Without the daily sweep, distinct TMDB
//     images requested through the proxy piled up until the next restart.

import path from "path";
import fs from "fs";
import crypto from "crypto";
import { db } from "./db";
import type { CountRow } from "./db/types";

export const CACHE_DIR = process.env.CACHE_DIR || path.join(process.cwd(), "cache");
if (!fs.existsSync(CACHE_DIR)) {
  fs.mkdirSync(CACHE_DIR);
}

// Drop a single cached image if no remaining row references it.
// Runs on a 100ms timer so callers can finish their DB transaction
// before we re-query reference counts.
export function cleanupCachedImage(imageUrl?: string | null) {
  if (!imageUrl || !imageUrl.includes("/api/image-proxy")) return;
  setTimeout(() => {
    try {
      const urlParam = new URLSearchParams(imageUrl.split("?")[1]).get("url");
      if (!urlParam) return;
      const hash = crypto.createHash("md5").update(urlParam).digest("hex");
      const ext = urlParam.split(".").pop()?.split("?")[0] || "jpg";
      const fileName = `${hash}.${ext}`;
      const filePath = path.join(CACHE_DIR, fileName);

      if (!fs.existsSync(filePath)) return;

      const showCnt = db
        .prepare("SELECT COUNT(*) as count FROM shows WHERE posterUrl = ?")
        .get(imageUrl) as CountRow | undefined;
      if (showCnt && showCnt.count > 0) return;
      const recCnt = db
        .prepare("SELECT COUNT(*) as count FROM recommendations WHERE posterUrl = ?")
        .get(imageUrl) as CountRow | undefined;
      if (recCnt && recCnt.count > 0) return;

      fs.unlinkSync(filePath);
    } catch (e) {
      console.error("Failed to cleanup image", imageUrl, e);
    }
  }, 100);
}

// Up to date within a day is enough: the sweep only keeps the cache from
// growing without end.
const SWEEP_INTERVAL_MS = 24 * 60 * 60 * 1000;
// A poster in search results or a dialog is cached before any row refers to
// it, so an orphan this new may still be on someone's screen.
const ORPHAN_MIN_AGE_MS = 60 * 60 * 1000;

export function startCacheSweeps() {
  // A few seconds after startup, so the migrations and any first-request
  // work have a chance to settle.
  setTimeout(runCacheSweep, 5000);
  setInterval(runCacheSweep, SWEEP_INTERVAL_MS).unref();
}

// Walks every file in CACHE_DIR and deletes those that no current row in
// shows / recommendations refers to and that are older than ORPHAN_MIN_AGE_MS.
export function runCacheSweep(now = Date.now()) {
  try {
    if (!fs.existsSync(CACHE_DIR)) return;
    const files = fs.readdirSync(CACHE_DIR);
    if (files.length === 0) return;

    const validFileNames = new Set<string>();

    const extractFileName = (url?: string | null) => {
      if (!url || !url.includes("/api/image-proxy")) return null;
      try {
        const urlParam = new URLSearchParams(url.split("?")[1]).get("url");
        if (!urlParam) return null;
        const hash = crypto.createHash("md5").update(urlParam).digest("hex");
        const ext = urlParam.split(".").pop()?.split("?")[0] || "jpg";
        return `${hash}.${ext}`;
      } catch {
        return null;
      }
    };

    const shows: any[] = db.prepare("SELECT posterUrl FROM shows").all();
    const recs: any[] = db.prepare("SELECT posterUrl FROM recommendations").all();

    shows.forEach((s) => {
      const f = extractFileName(s.posterUrl);
      if (f) validFileNames.add(f);
    });
    recs.forEach((r) => {
      const f = extractFileName(r.posterUrl);
      if (f) validFileNames.add(f);
    });

    let deletedCount = 0;
    for (const file of files) {
      if (file.startsWith(".")) continue;

      if (!validFileNames.has(file)) {
        try {
          const filePath = path.join(CACHE_DIR, file);
          if (now - fs.statSync(filePath).mtimeMs < ORPHAN_MIN_AGE_MS) continue;
          fs.unlinkSync(filePath);
          deletedCount++;
        } catch (e) {}
      }
    }

    if (deletedCount > 0) {
      console.log(`🧹 Cache sweep removed ${deletedCount} orphaned images.`);
    }
  } catch (e) {
    console.error("Cache sweep failed", e);
  }
}
