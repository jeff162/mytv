import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

import { addedPosition, addedStatus, statusAfterProgress } from "../../src/lib/showStatus";

type Row = Record<string, unknown>;
const fixture = JSON.parse(
  readFileSync(new URL("../../test/fixtures/show-status.json", import.meta.url), "utf8"),
) as {
  added: Array<{ id: string; added: Row; expected: string }>;
  progress: Array<{ id: string; progress: Row; expected: string }>;
  addedPosition: Array<{ id: string; added: Row; expected: { season: number; episode: number } }>;
};

test("show status: added", () => {
  for (const { id, added, expected } of fixture.added) {
    const input = {
      isMovie: false,
      start: false,
      caughtUp: false,
      hasAired: false,
      episode: 0,
      season: 1,
      firstSeason: 1,
      ...added,
    };
    assert.equal(addedStatus(input), expected, id);
  }
});

test("show status: where an added title starts", () => {
  for (const { id, added, expected } of fixture.addedPosition) {
    const input = {
      isMovie: false,
      caughtUp: false,
      latest: null,
      season: 1,
      episode: 0,
      firstSeason: 1,
      ...added,
    };
    assert.deepEqual(addedPosition(input as Parameters<typeof addedPosition>[0]), expected, id);
  }
});

test("show status: after Update Progress", () => {
  for (const { id, progress, expected } of fixture.progress) {
    const input = {
      isArchived: false,
      moved: false,
      caughtUp: false,
      hasAired: false,
      ...progress,
    };
    assert.equal(
      statusAfterProgress(input as Parameters<typeof statusAfterProgress>[0]),
      expected,
      id,
    );
  }
});

const AIRED = JSON.stringify({
  seasons: [{ season_number: 1, episode_count: 3, air_date: "2020-01-01" }],
});

// A fixture case as a stored show.
function row({ show }: { show: Row }, index: number) {
  return {
    id: `show-${index}`,
    title: `Show ${index}`,
    status: (show.status as string | undefined) ?? null,
    isArchived: show.isArchived ? 1 : 0,
    mediaType: show.isMovie ? "movie" : "tv",
    currentSeason: (show.currentSeason as number | undefined) ?? 1,
    currentEpisode: (show.currentEpisode as number | undefined) ?? 0,
    lastWatchedAt: (show.lastWatchedAt as number | undefined) ?? null,
    tmdbData: show.hasAired ? AIRED : null,
  };
}
