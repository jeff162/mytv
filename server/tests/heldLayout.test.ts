import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

import { holdLayout, type ListLayout } from "../../src/lib/heldLayout";

type Fixture = {
  cases: Array<{
    id: string;
    held: ListLayout | null;
    live: ListLayout;
    present: string[];
    expected: ListLayout;
  }>;
};

const fixture = JSON.parse(
  readFileSync(new URL("../../test/fixtures/held-layout.json", import.meta.url), "utf8"),
) as Fixture;

for (const c of fixture.cases) {
  test(`holdLayout: ${c.id}`, () => {
    const result = holdLayout(c.held, c.live, new Set(c.present));
    assert.deepEqual(result, c.expected);
    // Holding the result again changes nothing, which useHeldLayout relies on.
    assert.deepEqual(holdLayout(result, c.live, new Set(c.present)), result);
  });
}
