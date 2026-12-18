import assert from "node:assert/strict";
import crypto from "node:crypto";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import test from "node:test";

const tempDir = fs.mkdtempSync(path.join(os.tmpdir(), "mytv-image-cache-"));
const cacheDir = path.join(tempDir, "cache");
process.env.DB_NAME = path.join(tempDir, "test.db");
process.env.CACHE_DIR = cacheDir;

const { db } = await import("../db");
const { insertShow } = await import("../rowInserts");
const { runCacheSweep } = await import("../imageCache");

test.after(() => {
  db.close();
  fs.rmSync(tempDir, { recursive: true, force: true });
});

const HOUR = 60 * 60 * 1000;

// A cached poster as the proxy stores it, written `ageMs` ago, and the
// address a row refers to it by.
function cachedPoster(name: string, ageMs: number): { file: string; posterUrl: string } {
  const url = `https://image.tmdb.org/t/p/w500/${name}.jpg`;
  const file = path.join(cacheDir, `${crypto.createHash("md5").update(url).digest("hex")}.jpg`);
  fs.writeFileSync(file, "image");
  const written = new Date(Date.now() - ageMs);
  fs.utimesSync(file, written, written);
  return { file, posterUrl: `/api/image-proxy?url=${encodeURIComponent(url)}` };
}

test("a sweep removes old orphans, and keeps posters rows refer to and ones just fetched", () => {
  const oldOrphan = cachedPoster("old-orphan", 2 * HOUR);
  const newOrphan = cachedPoster("new-orphan", 0);
  const referenced = cachedPoster("referenced", 48 * HOUR);
  insertShow({
    id: "show-1",
    profileId: "profile-1",
    title: "Example",
    mediaType: "tv",
    tmdbId: 1,
    posterUrl: referenced.posterUrl,
  });

  runCacheSweep();

  assert.equal(fs.existsSync(oldOrphan.file), false);
  assert.equal(fs.existsSync(newOrphan.file), true);
  assert.equal(fs.existsSync(referenced.file), true);
});
