import assert from "node:assert/strict";
import crypto from "node:crypto";
import express from "express";
import fs from "node:fs";
import type { AddressInfo } from "node:net";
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

// The proxy's outgoing fetches are answered here and recorded; the test's own requests to the
// local server go through.
const realFetch = globalThis.fetch;
const fetched: string[] = [];
let answer: () => Response = () => new Response("unset", { status: 500 });
globalThis.fetch = async (input, init) => {
  const url = input instanceof Request ? input.url : String(input);
  if (new URL(url).hostname === "127.0.0.1") return realFetch(input, init);
  fetched.push(url);
  return answer();
};

const app = express();
app.use(imageProxyRoutes);
const server = app.listen(0, "127.0.0.1");
await new Promise((resolve) => server.once("listening", resolve));
const { port } = server.address() as AddressInfo;

test.after(() => {
  server.closeAllConnections();
  server.close();
  globalThis.fetch = realFetch;
  db.close();
  fs.rmSync(tempDir, { recursive: true, force: true });
});

test.beforeEach(() => {
  fetched.length = 0;
});

function proxy(url: string) {
  return fetch(`http://127.0.0.1:${port}/api/image-proxy?url=${encodeURIComponent(url)}`, {
    redirect: "manual",
  });
}

function cacheFile(url: string, ext: string) {
  return path.join(cacheDir, `${crypto.createHash("md5").update(url).digest("hex")}.${ext}`);
}

test("a cached poster is served from a cache folder under a hidden folder", async () => {
  const url = "https://image.tmdb.org/t/p/w342/poster.jpg";
  fs.writeFileSync(cacheFile(url, "jpg"), "poster bytes");

  const response = await proxy(url);
  assert.equal(response.status, 200);
  assert.equal(await response.text(), "poster bytes");
});

// Anyone who can reach the server can call the proxy, so anything but a TMDB image would have the
// server fetch on their behalf.
test("addresses other than a TMDB image are refused without fetching them", async () => {
  for (const url of [
    "http://127.0.0.1:2019/config/",
    "http://192.168.1.1/",
    "http://image.tmdb.org/t/p/w500/poster.jpg",
    "https://image.tmdb.org.example.com/t/p/w500/poster.jpg",
    "https://image.tmdb.org:8443/t/p/w500/poster.jpg",
    "https://user@image.tmdb.org/t/p/w500/poster.jpg",
    "https://image.tmdb.org/t/p/w500/poster.jpg?copy=2",
    "https://image.tmdb.org/t/p/w500/poster.html",
    "https://image.tmdb.org/t/p/w500/../../admin.jpg",
    "https://image.tmdb.org/t/p/w500/%2e%2e/poster.jpg",
    "https://image.tmdb.org/3/movie/1.jpg",
    "//example.com/poster.jpg",
    "/api/profiles",
  ]) {
    const response = await proxy(url);
    assert.equal(response.status, 400, url);
  }
  assert.deepEqual(fetched, []);
});

test("a fetched poster is cached and served as an inert image", async () => {
  const url = "https://image.tmdb.org/t/p/w500/fetched.png";
  answer = () => new Response("png bytes", { headers: { "content-type": "image/png" } });

  const response = await proxy(url);
  assert.equal(response.status, 200);
  assert.equal(await response.text(), "png bytes");
  assert.match(response.headers.get("content-type") ?? "", /^image\/png/);
  assert.match(response.headers.get("content-security-policy") ?? "", /sandbox/);
  assert.equal(fs.readFileSync(cacheFile(url, "png"), "utf8"), "png bytes");
  assert.deepEqual(fetched, [url]);
});

test("a response that is not an image is not cached, and the browser is sent to TMDB", async () => {
  const url = "https://image.tmdb.org/t/p/w500/page.jpg";
  answer = () => new Response("<script>", { headers: { "content-type": "text/html" } });

  const response = await proxy(url);
  assert.equal(response.status, 302);
  assert.equal(response.headers.get("location"), url);
  assert.equal(fs.existsSync(cacheFile(url, "jpg")), false);
});

test("a response larger than an image can be is not cached", async () => {
  const url = "https://image.tmdb.org/t/p/original/huge.jpg";
  const chunk = new Uint8Array(1024 * 1024);
  const chunks = 64;
  let sent = 0;
  // Without a length, so only counting what arrives can stop it.
  answer = () =>
    new Response(
      new ReadableStream({
        pull(controller) {
          if (sent++ < chunks) controller.enqueue(chunk);
          else controller.close();
        },
      }),
      { headers: { "content-type": "image/jpeg" } },
    );

  const response = await proxy(url);
  assert.equal(response.status, 302);
  assert.equal(fs.existsSync(cacheFile(url, "jpg")), false);
  assert.ok(sent < chunks, "the download was read to the end");
});
