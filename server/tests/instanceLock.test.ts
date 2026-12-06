import assert from "node:assert/strict";
import fs from "node:fs";
import net from "node:net";
import os from "node:os";
import path from "node:path";
import test from "node:test";

import { claimInstance, databaseClaim, lockPort, mdnsClaim } from "../../shared/instanceLock";

test("a lock another MyTV holds is refused as MyTV's, and the holder hears the knock", async () => {
  const claim = mdnsClaim(`lock-test-${process.pid}`);
  let knocks = 0;
  const first = await claimInstance([claim], () => knocks++);
  assert.ok(first.owned);
  try {
    const second = await claimInstance([claim]);
    assert.equal(second.owned, false);
    assert.ok(!second.owned && second.heldByMyTv);
    await new Promise((resolve) => setTimeout(resolve, 100));
    assert.equal(knocks, 1);
  } finally {
    first.release();
  }
  const third = await claimInstance([claim]);
  assert.ok(third.owned, "a released lock can be taken again");
  third.release();
});

test("a lock port some other program holds is not taken for another MyTV", async () => {
  const claim = mdnsClaim(`lock-test-other-${process.pid}`);
  const other = net.createServer((socket) => socket.end("hello\n"));
  await new Promise<void>((resolve) => other.listen(lockPort(claim), "127.0.0.1", resolve));
  try {
    const result = await claimInstance([claim]);
    assert.equal(result.owned, false);
    assert.ok(!result.owned && !result.heldByMyTv);
  } finally {
    other.close();
  }
});

test("two paths to one database are one lock", () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "mytv-lock-"));
  try {
    fs.mkdirSync(path.join(dir, "data"));
    fs.symlinkSync(path.join(dir, "data"), path.join(dir, "link"));
    const viaFolder = databaseClaim(path.join(dir, "data", "mytv.db"));
    const viaLink = databaseClaim(path.join(dir, "link", "mytv.db"));
    assert.equal(viaLink.key, viaFolder.key);
    assert.equal(lockPort(viaLink), lockPort(viaFolder));
    assert.notEqual(databaseClaim(path.join(dir, "data", "other.db")).key, viaFolder.key);
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});
