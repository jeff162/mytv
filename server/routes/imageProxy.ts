/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// `/api/image-proxy?url=...` fetches a TMDB poster once and caches it on disk under CACHE_DIR.
// Subsequent requests for the same URL are served from disk. On a failed fetch the route
// 302-redirects to the original URL as a graceful fallback, so a TMDB outage doesn't blank every
// poster.
//
// - Only TMDB image addresses are fetched (`proxiedImageUrl`). The route needs no profile, and
//   anyone who can reach the server can call it, so an open proxy would let them have the server
//   fetch addresses only it can reach, such as services on its own machine, and read the replies.
//   Every poster address the clients store is built from TMDB_IMAGE_BASE.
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
import { TMDB_IMAGE_BASE } from "../services/tmdb";

const router = apiRouter();

// Well above TMDB's largest original-size images, so the cap only stops something that isn't one.
const MAX_IMAGE_BYTES = 25 * 1024 * 1024;

const TMDB_IMAGE_ORIGIN = new URL(TMDB_IMAGE_BASE).origin;
// `/t/p/<size>/<file>.<ext>`, as TMDB_IMAGE_BASE plus a size and a `poster_path`.
const TMDB_IMAGE_PATH = new RegExp(
  `^${new URL(TMDB_IMAGE_BASE).pathname}/[a-z0-9_]+/[A-Za-z0-9_-]+\\.(jpe?g|png|webp|svg)$`,
);

/** The URL and the cache file's extension, or null when the URL isn't a TMDB image. */
function proxiedImageUrl(raw: string): { url: string; ext: string } | null {
  let parsed: URL;
  try {
    parsed = new URL(raw);
  } catch {
    return null;
  }
  const match = TMDB_IMAGE_PATH.exec(parsed.pathname);
  // `origin` leaves out credentials, and the path leaves out the query and fragment.
  const extra = parsed.username || parsed.password || parsed.search || parsed.hash;
  if (parsed.origin !== TMDB_IMAGE_ORIGIN || extra || !match) return null;
  // `URL` normalizes a default port and dot segments away, so an address that differs from its
  // parsed form is not the image the checks above saw.
  if (parsed.href !== raw) return null;
  return { url: raw, ext: match[1] };
}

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
  const { url: raw } = req.query;
  const image = typeof raw === "string" ? proxiedImageUrl(raw) : null;
  if (!image) return res.status(400).send("Only TMDB images can be fetched through MyTV.");
  const { url, ext } = image;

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
    console.error(`Image proxy failed for ${url}:`, e);
    res.redirect(url); // Fallback to original URL
  }
});

export default router;
