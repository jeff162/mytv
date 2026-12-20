import assert from "node:assert/strict";
import test from "node:test";

import fixture from "../../test/fixtures/title-freshness.json";
import {
  hasEnded,
  isNewerCopy,
  isOutOfDate,
  isRefreshedWeekly,
  JUST_FETCHED_MS,
  MAX_TITLE_AGE_MS,
  type TitleCopy,
  type TitleUse,
} from "../titleFreshness";
import type { MediaType } from "../../src/lib/titleIdentity";

// clients/flutter/test/title_freshness_test.dart reads the same cases.

const copy = (given: Partial<TitleCopy>): TitleCopy => ({
  hasDetails: true,
  hasPoster: false,
  watchRegion: "US",
  fetchedAt: null,
  ...given,
});

for (const { name, offered, held, asksTmdb = true, takes } of fixture.newerCopy) {
  test(`which copy is kept: ${name}`, () => {
    const holder = { watchRegion: "US", asksTmdb };
    assert.equal(isNewerCopy(copy(offered), held && copy(held), holder), takes);
  });
}

for (const { name, title, due, dueForAll } of fixture.outOfDate) {
  test(`which titles are fetched again: ${name}`, () => {
    const { ageHours, ...rest } = title as { ageHours?: number } & Partial<TitleCopy>;
    const { now } = fixture;
    const fetchedAt = ageHours === undefined ? null : now - ageHours * 60 * 60 * 1000;
    const isDue = (maxAge: number) =>
      isOutOfDate(copy({ ...rest, fetchedAt }), { watchRegion: "US", maxAge, now });
    assert.equal(isDue(MAX_TITLE_AGE_MS), due);
    assert.equal(isDue(JUST_FETCHED_MS), dueForAll);
  });
}

for (const { name, mediaType, uses, details, weekly } of fixture.refreshedWeekly) {
  test(`which titles are refreshed weekly: ${name}`, () => {
    assert.equal(
      isRefreshedWeekly(mediaType as MediaType, uses as TitleUse[], hasEnded(details)),
      weekly,
    );
  });
}
