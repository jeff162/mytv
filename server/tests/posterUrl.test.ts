import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

import { readPosterUrl } from "../../src/lib/posterUrl";

const fixture = JSON.parse(
  readFileSync(new URL("../../test/fixtures/poster-addresses.json", import.meta.url), "utf8"),
) as { loaded: string[]; refused: string[] };

test("poster addresses the fixture loads are kept as they are", () => {
  for (const address of fixture.loaded) assert.equal(readPosterUrl(address), address, address);
});

test("poster addresses the fixture refuses are dropped", () => {
  for (const address of fixture.refused) assert.equal(readPosterUrl(address), null, address);
  assert.equal(readPosterUrl(null), null);
  assert.equal(readPosterUrl(42), null);
});
