/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Local image cache used by the `/api/image-proxy` route.
//
// TMDB / DiceBear avatars are fetched once and stored under
// `<repo>/cache/<md5(url)>.<ext>`. Anything that points at an
// `/api/image-proxy?url=...` URL is treated as a reference into
// that cache; deleting the referencing row should free the file.
// This module owns:
//   - the cache directory (created on first import)
//   - `cleanupCachedImage(url)` — drop a file if no row still
//     references it (called after row delete / avatar swap)
//   - `runCacheSweep()` — periodic GC for orphans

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

      const profileCnt = db
        .prepare("SELECT COUNT(*) as count FROM profiles WHERE avatar = ?")
        .get(imageUrl) as CountRow | undefined;
      if (profileCnt && profileCnt.count > 0) return;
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

// Periodic sweep for orphaned cache files. Walks every file in
// CACHE_DIR and deletes anything whose md5 hash isn't referenced
// by a current row in profiles / shows / recommendations.
export function runCacheSweep() {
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
    const profiles: any[] = db.prepare("SELECT avatar FROM profiles").all();

    shows.forEach((s) => {
      const f = extractFileName(s.posterUrl);
      if (f) validFileNames.add(f);
    });
    recs.forEach((r) => {
      const f = extractFileName(r.posterUrl);
      if (f) validFileNames.add(f);
    });
    profiles.forEach((p) => {
      const f = extractFileName(p.avatar);
      if (f) validFileNames.add(f);
    });

    let deletedCount = 0;
    for (const file of files) {
      if (file.startsWith(".")) continue;

      if (!validFileNames.has(file)) {
        try {
          fs.unlinkSync(path.join(CACHE_DIR, file));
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
