import assert from "node:assert/strict";
import test from "node:test";

import fixture from "../../test/fixtures/title-match.json";
import { isPositionListed, matchedShowUpdate } from "../../src/lib/titleMatch";
import type { SearchResult, Show } from "../../src/lib/types";
import { getNextEpisodeString } from "../../src/lib/utils";

// clients/flutter/test/title_match_test.dart reads the same cases.

for (const { name, mediaType, show: entered, details, expected } of fixture.cases) {
  test(`found on TMDB: ${name}`, () => {
    const show = { ...entered, id: "show-1", mediaType, status: "watching" } as unknown as Show;
    const update = matchedShowUpdate(show, {
      tmdbId: details.id,
      mediaType,
      title: "name" in details ? details.name : details.title,
      tmdbData: JSON.stringify(details),
    } as unknown as SearchResult);

    assert.equal(update.tmdbId, details.id);
    assert.equal(update.title, expected.title);
    assert.equal(update.lastAcknowledgedEpisode ?? null, expected.lastAcknowledgedEpisode);
    if (mediaType === "movie") return;
    const matched = { ...show, ...update };
    assert.equal(isPositionListed(matched), expected.positionListed);
    if (expected.positionListed) assert.equal(getNextEpisodeString(matched), expected.upNext);
  });
}
