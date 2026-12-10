import assert from "node:assert/strict";
import express from "express";
import fs from "node:fs";
import http from "node:http";
import type { AddressInfo } from "node:net";
import os from "node:os";
import path from "node:path";
import test from "node:test";

import { refuseOtherHost } from "../hostCheck";
import {
  createFlutterWebApp,
  findFlutterWebDir,
  missingFlutterWebBuildMessage,
} from "../flutterWeb";

const tempDir = fs.mkdtempSync(path.join(os.tmpdir(), "mytv-flutter-web-"));
const buildDir = path.join(tempDir, "web");
fs.mkdirSync(buildDir);
fs.writeFileSync(path.join(buildDir, "index.html"), "<!doctype html><title>MyTV</title>");
fs.writeFileSync(path.join(buildDir, "main.dart.js"), "// app");

test.after(() => {
  fs.rmSync(tempDir, { recursive: true, force: true });
});

async function start(app: express.Express) {
  const server = app.listen(0, "127.0.0.1");
  await new Promise((resolve) => server.once("listening", resolve));
  const { port } = server.address() as AddressInfo;
  return { server, baseUrl: `http://127.0.0.1:${port}` };
}

test("the Flutter web port answers the API and serves the build uncached", async () => {
  const api = express.Router();
  api.get("/api/config", (_req, res) => res.json({ ok: true }));
  const hostCheck = refuseOtherHost(new Set(["localhost"]));
  const { server, baseUrl } = await start(createFlutterWebApp(hostCheck, api, buildDir));
  try {
    const apiResponse = await fetch(`${baseUrl}/api/config`);
    assert.equal(apiResponse.status, 200);
    assert.deepEqual(await apiResponse.json(), { ok: true });

    for (const file of ["/", "/main.dart.js"]) {
      const response = await fetch(`${baseUrl}${file}`);
      assert.equal(response.status, 200, file);
      assert.equal(response.headers.get("cache-control"), "no-cache", file);
    }

    // The same names as the main port: a request made to another is refused.
    const { port } = server.address() as AddressInfo;
    for (const route of ["/api/config", "/main.dart.js"]) {
      const status = await new Promise<number | undefined>((resolve, reject) => {
        http
          .get(
            { host: "127.0.0.1", port, path: route, headers: { host: "elsewhere.example" } },
            (res) => {
              res.resume();
              resolve(res.statusCode);
            },
          )
          .on("error", reject);
      });
      assert.equal(status, 403, route);
    }
  } finally {
    server.close();
  }
});

test("MYTV_FLUTTER_WEB_DIR names the build, and a folder without one is not served", () => {
  try {
    process.env.MYTV_FLUTTER_WEB_DIR = buildDir;
    assert.equal(findFlutterWebDir("/nowhere"), buildDir);
    process.env.MYTV_FLUTTER_WEB_DIR = tempDir;
    assert.equal(findFlutterWebDir("/nowhere"), null);
  } finally {
    delete process.env.MYTV_FLUTTER_WEB_DIR;
  }
});

test("with MYTV_FLUTTER_WEB_DIR set, the missing-build advice names that folder", () => {
  try {
    // The tarball unpacked without stripping its top folder: the build is one level down.
    process.env.MYTV_FLUTTER_WEB_DIR = tempDir;
    const nested = missingFlutterWebBuildMessage();
    assert.match(nested, /one folder below/);
    assert.ok(nested.includes(`-C ${tempDir} --strip-components=1`));

    process.env.MYTV_FLUTTER_WEB_DIR = path.join(tempDir, "empty");
    const empty = missingFlutterWebBuildMessage();
    assert.ok(empty.includes(path.join(tempDir, "empty")));
    assert.doesNotMatch(empty, /clients\/flutter\/build/);
  } finally {
    delete process.env.MYTV_FLUTTER_WEB_DIR;
  }
});
