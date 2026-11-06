import assert from "node:assert/strict";
import crypto from "node:crypto";
import { readFileSync } from "node:fs";
import test, { mock } from "node:test";

import {
  decryptBundle,
  encryptBundle,
  parseEnvelope,
  type ShareBundleData,
} from "../services/share";

// The same vector is checked by clients/flutter/test/share_bundle_test.dart,
// so a code built by either client opens in the other.
const vector = JSON.parse(
  readFileSync(new URL("../../test/fixtures/share-bundle.json", import.meta.url), "utf8"),
) as {
  secret: string;
  senderId: string;
  iv: string;
  bundle: ShareBundleData;
  plaintext: string;
  armored: string;
};

test("encryptBundle produces the shared vector for a fixed IV", (t) => {
  const iv = Buffer.from(vector.iv, "base64");
  t.after(() => mock.restoreAll());
  mock.method(crypto, "randomBytes", () => iv);

  assert.equal(JSON.stringify(vector.bundle), vector.plaintext);
  assert.equal(encryptBundle(vector.bundle, vector.secret, vector.senderId), vector.armored);
});

test("the shared vector parses and decrypts to its bundle", () => {
  const envelope = parseEnvelope(vector.armored);
  assert.ok(envelope);
  assert.equal(envelope.senderId, vector.senderId);
  assert.equal(envelope.senderName, vector.bundle.senderName);

  const result = decryptBundle(envelope, ["WRONGKEY", vector.secret]);
  assert.ok("bundle" in result);
  assert.deepEqual(result.bundle, vector.bundle);
});

test("the shared vector does not decrypt with another secret", () => {
  const envelope = parseEnvelope(vector.armored);
  assert.ok(envelope);
  assert.ok("error" in decryptBundle(envelope, ["WRONGKEY"]));
});
