/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// `/api/image-proxy?url=...` fetches a TMDB poster once and caches it on disk under CACHE_DIR.
// Subsequent requests for the same URL are served from disk. On a failed fetch the route
// 302-redirects to the original URL as a graceful fallback, so a TMDB outage doesn't blank every
// poster.
//
// - Only TMDB image addresses are fetched (`tmdbImageExtension`, src/lib/posterUrl.ts). The route
//   needs no profile, and anyone who can reach the server can call it, so an open proxy would let
//   them have the server fetch addresses only it can reach, such as services on its own machine,
//   and read the replies.
// - The address has no query, port or credentials, so each cached file is one TMDB image: distinct
//   query strings on the same image would each be stored again.
// - A response is stored only when it is an image within MAX_IMAGE_BYTES and came without a
//   redirect, so the server never fetches from another host on TMDB's behalf.
// - The on-disk filename is `md5(url).<ext>`, with the extension from the TMDB path; imageCache.ts
//   derives the same name to clean the file up.

import type { Response as ExpressResponse } from "express";
import { apiRouter } from "../apiRouter";
import path from "path";
import fs from "fs";
import crypto from "crypto";
import { CACHE_DIR } from "../imageCache";
import { tmdbImageExtension } from "../../src/lib/posterUrl";

const router = apiRouter();

// Well above TMDB's largest original-size images, so the cap only stops something that isn't one.
const MAX_IMAGE_BYTES = 25 * 1024 * 1024;

async function readImage(response: Response): Promise<Buffer> {
  if (!response.ok) throw new Error(`HTTP ${response.status}`);
  const type = response.headers.get("content-type") ?? "";
  if (!type.startsWith("image/")) throw new Error(`not an image (${type || "no content type"})`);
  if (!response.body) throw new Error("no body");
  if (Number(response.headers.get("content-length")) > MAX_IMAGE_BYTES) {
    throw new Error("larger than an image can be");
  }
  const chunks: Uint8Array[] = [];
  let size = 0;
  for await (const chunk of response.body) {
    size += chunk.byteLength;
    // Leaving the loop cancels the download.
    if (size > MAX_IMAGE_BYTES) throw new Error("larger than an image can be");
    chunks.push(chunk);
  }
  return Buffer.concat(chunks);
}

// The cache only ever holds images, but an SVG opened on its own runs its scripts as this site, so
// a cached file is sent as an inert document.
function sendCached(res: ExpressResponse, fileName: string) {
  res.set({
    "Content-Security-Policy": "default-src 'none'; style-src 'unsafe-inline'; sandbox",
    "X-Content-Type-Options": "nosniff",
  });
  // Sent by name from the cache folder as root, not by full path: `send` refuses any path with a
  // folder whose name starts with a dot, and checks only the part below the root. The headless
  // Linux package keeps the cache in ~/.local/share/mytv, where every poster answered 404.
  res.sendFile(fileName, { root: path.resolve(CACHE_DIR) });
}

router.get("/api/image-proxy", async (req, res) => {
  const { url } = req.query;
  const ext = typeof url === "string" ? tmdbImageExtension(url) : null;
  if (typeof url !== "string" || !ext) {
    return res.status(400).send("Only TMDB images can be fetched through MyTV.");
  }

  const hash = crypto.createHash("md5").update(url).digest("hex");
  const fileName = `${hash}.${ext}`;
  const filePath = path.join(CACHE_DIR, fileName);

  if (fs.existsSync(filePath)) {
    return sendCached(res, fileName);
  }

  try {
    const buffer = await readImage(await fetch(url, { redirect: "error" }));
    fs.writeFileSync(filePath, buffer);
    sendCached(res, fileName);
  } catch (e) {
    console.error("Image proxy failed for %s:", url, e);
    res.redirect(url); // Fallback to original URL
  }
});

export default router;
