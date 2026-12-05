/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// `/api/image-proxy?url=...` fetches an external image once and
// caches it on disk under `<repo>/cache`. Subsequent requests for
// the same URL are served from disk. On a network failure the
// route 302-redirects to the original URL as a graceful fallback,
// so a TMDB outage doesn't blank every poster.
//
// The on-disk filename is `md5(url).<ext>` — see imageCache.ts
// for the matching cleanup logic that keys off the same hash.

import { Router } from "express";
import path from "path";
import fs from "fs";
import crypto from "crypto";
import { CACHE_DIR } from "../imageCache";

const router = Router();

router.get("/api/image-proxy", async (req, res) => {
  const { url } = req.query;
  if (!url || typeof url !== "string") return res.status(400).send("URL required");

  // Avoid double-proxying or relative URLs which fetch() can't handle
  if (!url.startsWith("http")) {
    return res.redirect(url);
  }

  const hash = crypto.createHash("md5").update(url).digest("hex");

  // Safety check for extension to avoid path traversal or invalid filenames
  let ext = "jpg";
  try {
    const urlObj = new URL(url);
    const pathParts = urlObj.pathname.split(".");
    if (pathParts.length > 1) {
      const lastPart = pathParts.pop()?.split("?")[0];
      if (lastPart && lastPart.length <= 5 && /^[a-zA-Z0-9]+$/.test(lastPart)) {
        ext = lastPart;
      }
    }

    // Special logic for common image formats without dots in path
    if (url.toLowerCase().includes("/svg")) ext = "svg";
    if (url.toLowerCase().includes("/png")) ext = "png";
    if (url.toLowerCase().includes("/jpg") || url.toLowerCase().includes("/jpeg")) ext = "jpg";
  } catch (e) {
    // Fallback to jpg if URL parsing fails
  }

  const fileName = `${hash}.${ext}`;
  const filePath = path.join(CACHE_DIR, fileName);
  // Sent by name from the cache folder as root, not by full path: `send` refuses any path with a
  // folder whose name starts with a dot, and checks only the part below the root. The headless
  // Linux package keeps the cache in ~/.local/share/mytv, where every poster answered 404.
  const sendCached = () => res.sendFile(fileName, { root: path.resolve(CACHE_DIR) });

  if (fs.existsSync(filePath)) {
    return sendCached();
  }

  try {
    const response = await fetch(url);
    if (!response.ok) throw new Error(`HTTP ${response.status}`);
    const buffer = Buffer.from(await response.arrayBuffer());
    fs.writeFileSync(filePath, buffer);
    sendCached();
  } catch (e) {
    console.error(`Image proxy failed for ${url}:`, e);
    res.redirect(url); // Fallback to original URL
  }
});

export default router;
