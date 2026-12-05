import assert from "node:assert/strict";
import crypto from "node:crypto";
import express from "express";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import test from "node:test";

// The headless Linux package keeps the cache in ~/.local/share/mytv, a path with a hidden folder.
const tempDir = fs.mkdtempSync(path.join(os.tmpdir(), "mytv-image-proxy-"));
const cacheDir = path.join(tempDir, ".local", "share", "mytv", "cache");
fs.mkdirSync(cacheDir, { recursive: true });
process.env.DB_NAME = path.join(tempDir, "test.db");
process.env.CACHE_DIR = cacheDir;

const { db } = await import("../db");
const imageProxyRoutes = (await import("../routes/imageProxy")).default;

test.after(() => {
  db.close();
  fs.rmSync(tempDir, { recursive: true, force: true });
});

test("a cached poster is served from a cache folder under a hidden folder", async () => {
  const url = "https://image.tmdb.org/t/p/w342/poster.jpg";
  const hash = crypto.createHash("md5").update(url).digest("hex");
  fs.writeFileSync(path.join(cacheDir, `${hash}.jpg`), "poster bytes");

  const app = express();
  app.use(imageProxyRoutes);
  const server = app.listen(0, "127.0.0.1");
  await new Promise((resolve) => server.once("listening", resolve));
  try {
    const { port } = server.address() as { port: number };
    const response = await fetch(
      `http://127.0.0.1:${port}/api/image-proxy?url=${encodeURIComponent(url)}`,
      { redirect: "manual" },
    );
    assert.equal(response.status, 200);
    assert.equal(await response.text(), "poster bytes");
  } finally {
    server.close();
  }
});
