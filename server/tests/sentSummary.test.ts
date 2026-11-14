import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

import { countSentToFriend, type SentRecord, type ShowKey } from "../../src/lib/sentRecord";

type Fixture = {
  cases: Array<{
    id: string;
    sent: SentRecord[];
    shows: ShowKey[];
    friends: string[];
    expected: Record<string, number>;
  }>;
};

const fixture = JSON.parse(
  readFileSync(new URL("../../test/fixtures/sent-summary.json", import.meta.url), "utf8"),
) as Fixture;

for (const fixtureCase of fixture.cases) {
  test(`sent summary fixture: ${fixtureCase.id}`, () => {
    const actual: Record<string, number> = {};
    for (const friend of fixtureCase.friends) {
      actual[friend] = countSentToFriend(fixtureCase.shows, fixtureCase.sent, friend);
    }
    assert.deepEqual(actual, fixtureCase.expected);
  });
}
