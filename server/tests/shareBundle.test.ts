import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

import { findArmoredBlock, parseImportBundle } from "../../src/lib/bundleUtils";
import {
  buildShareCode,
  readShareCode,
  shareMessage,
  type ShareBundleData,
  type ShareCode,
} from "../services/share";

// The same fixture is checked by clients/flutter/test/share_bundle_test.dart,
// so a code built by either client reads in the other.
const fixture = JSON.parse(
  readFileSync(new URL("../../test/fixtures/share-bundle.json", import.meta.url), "utf8"),
) as {
  senderId: string;
  bundle: ShareBundleData;
  code: ShareCode;
  message: string;
};

test("a code builds to the shared fixture's code and message", () => {
  const code = buildShareCode(fixture.senderId, fixture.bundle);
  assert.equal(JSON.stringify(code), JSON.stringify(fixture.code));
  assert.equal(shareMessage(code), fixture.message);
});

test("the shared message reads back to its code", () => {
  assert.deepEqual(readShareCode(fixture.message), { ok: true, code: fixture.code });
  // Its block alone, as a chat app might leave it, and the code's JSON, as a
  // recommendations file holds it.
  const block = fixture.message.slice(fixture.message.indexOf("-----BEGIN"));
  assert.deepEqual(readShareCode(block), { ok: true, code: fixture.code });
  assert.deepEqual(readShareCode(fixture.code), { ok: true, code: fixture.code });
});

test("a message rewrapped by a chat app still reads", () => {
  const lines = fixture.message.split("\n");
  const body = lines.at(-2)!;
  const wrapped = body.match(/.{1,76}/g)!.join("\r\n");
  const pasted = [
    ...lines.slice(0, -3),
    "—————BEGIN MYTV BUNDLE–––––",
    wrapped,
    "-----END MYTV BUNDLE—————",
  ]
    .join("\n")
    .replaceAll("'", "’");
  assert.deepEqual(readShareCode(pasted), { ok: true, code: fixture.code });
});

test("a code that is not this version's, or was changed, is refused", () => {
  const armor = (json: unknown) =>
    `-----BEGIN MYTV BUNDLE-----\n${Buffer.from(JSON.stringify(json)).toString("base64")}\n-----END MYTV BUNDLE-----`;
  assert.deepEqual(readShareCode("no code here"), { ok: false, reason: "notACode" });
  assert.deepEqual(readShareCode(armor({ ...fixture.code, v: 1 })), {
    ok: false,
    reason: "older",
  });
  assert.deepEqual(readShareCode(armor({ ...fixture.code, v: 3 })), {
    ok: false,
    reason: "newer",
  });
  assert.deepEqual(readShareCode({ type: "mytv-backup-all" }), { ok: false, reason: "notACode" });
  assert.deepEqual(readShareCode(armor({ ...fixture.code, senderName: "Mallory" })), {
    ok: false,
    reason: "damaged",
  });
  const { integrityHash: _hash, ...unhashed } = fixture.code;
  assert.deepEqual(readShareCode(armor(unhashed)), { ok: false, reason: "damaged" });
  assert.deepEqual(readShareCode("-----BEGIN MYTV BUNDLE-----\nAAAA\n-----END MYTV BUNDLE-----"), {
    ok: false,
    reason: "damaged",
  });
});

// A block found with one pattern backtracked on a run of spaces with no END
// marker, taking time that grew with the square of its length: 150,000 spaces
// held the server for seconds. The web app reads pasted text with the same
// function (src/lib/bundleUtils.ts).
test("a long run of spaces with no end marker is read at once, by the server and the web app", () => {
  const pasted = `-----BEGIN MYTV BUNDLE-----A${" ".repeat(200_000)}`;
  const started = performance.now();
  assert.deepEqual(readShareCode(pasted), { ok: false, reason: "notACode" });
  assert.equal(parseImportBundle(pasted), null);
  assert.ok(performance.now() - started < 1000, `took ${performance.now() - started} ms`);
});

test("a block with something other than base64 between its markers is damaged", () => {
  const pasted = "-----BEGIN MYTV BUNDLE-----\nnot a code!\n-----END MYTV BUNDLE-----";
  assert.deepEqual(readShareCode(pasted), { ok: false, reason: "damaged" });
  assert.equal(findArmoredBlock(pasted), "damaged");
});
