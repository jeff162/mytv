import assert from "node:assert/strict";
import { test } from "node:test";

import { fingerprintMatches } from "../caddyLink";

const certificate = {
  sha256:
    "97:66:65:E9:BF:B5:5B:4B:9B:28:32:62:74:CC:28:F0:54:C7:A5:58:42:AF:78:12:5F:53:E3:DB:0A:C4:5C:24",
  sha1: "4F:24:0B:B2:49:28:E2:AC:E9:1D:69:4B:82:62:87:A5:C3:2A:4C:AB",
};

test("a fingerprint matches whatever case and separators the device shows", () => {
  // As an iPhone shows it.
  const iphone =
    "97 66 65 e9 bf b5 5b 4b 9b 28 32 62 74 cc 28 f0 54 c7 a5 58 42 af 78 12 5f 53 e3 db 0a c4 5c 24";
  assert.equal(fingerprintMatches(iphone, certificate), true);
  // Windows's Thumbprint is the SHA-1, without separators.
  assert.equal(fingerprintMatches("4f240bb24928e2ace91d694b826287a5c32a4cab", certificate), true);
});

test("another certificate's fingerprint does not match", () => {
  const other =
    "c2 44 b8 18 f2 86 1a 73 0f cb 9b 8d ae 01 dc ca f3 55 25 5c cf ea 60 1c 37 7d 83 77 d2 6f 4b 83";
  assert.equal(fingerprintMatches(other, certificate), false);
});

test("nothing is said until a whole fingerprint is entered", () => {
  assert.equal(fingerprintMatches("", certificate), null);
  assert.equal(fingerprintMatches("97 66 65", certificate), null);
});
