import assert from "node:assert/strict";
import fs from "node:fs";
import net from "node:net";
import os from "node:os";
import path from "node:path";
import test from "node:test";

import {
  claimInstance,
  databaseClaim,
  lockPort,
  mdnsClaim,
  portClaim,
} from "../../shared/instanceLock";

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

// Linux hands out ports from 32768 for outgoing connections, Windows and macOS from 49152. A lock
// port among them is sometimes taken already, and MyTV then refuses to start.
test("lock ports stay below the system's temporary ports, each kind in its own block", () => {
  const blocks = [
    (n: number) => databaseClaim(`/lock-test/${n}.db`),
    (n: number) => portClaim(n),
    (n: number) => mdnsClaim(`lock-test-${n}`),
  ].map((claim) => {
    const ports = Array.from({ length: 20_000 }, (_, n) => lockPort(claim(n)));
    return { lowest: Math.min(...ports), highest: Math.max(...ports) };
  });
  blocks.sort((a, b) => a.lowest - b.lowest);

  assert.ok(blocks[0].lowest >= 1024);
  assert.ok(blocks[0].highest < blocks[1].lowest, "two kinds of lock share ports");
  assert.ok(blocks[1].highest < blocks[2].lowest, "two kinds of lock share ports");
  assert.ok(blocks[2].highest < 32768);
});
