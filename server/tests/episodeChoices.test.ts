import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import {
  addChoice,
  applyChoices,
  changedMarks,
  datedMarks,
  restoredMarks,
  withMarks,
  type EpisodeChoice,
  type EpisodeMarkLike,
} from "../../src/lib/episodeMarks";
import { getNextWatchableEpisode, getWatchedChoice } from "../../src/lib/utils";
import type { Show } from "../../src/lib/types";

const fixture = JSON.parse(
  readFileSync(new URL("../../test/fixtures/episode-choices.json", import.meta.url), "utf8"),
);
const marksOf = (marks: Record<string, string>) =>
  Object.entries(marks).map(([key, state]) => {
    const [seasonNumber, episodeNumber] = key.split(":").map(Number);
    return { seasonNumber, episodeNumber, state } as EpisodeMarkLike;
  });
const byEpisode = (marks: EpisodeMarkLike[]) =>
  Object.fromEntries(marks.map((m) => [`${m.seasonNumber}:${m.episodeNumber}`, m.state]));

for (const c of fixture.cases) {
  test(`episode choice: ${c.id}`, () => {
    const show = {
      currentSeason: c.position[0],
      currentEpisode: c.position[1],
      marks: marksOf(c.marks),
    };
    const choices = c.choices.reduce(
      (made: EpisodeChoice[], [kind, season, episode]: any) =>
        addChoice(made, { kind, season, episode }),
      [],
    );
    const after = applyChoices(show, choices);
    const changes = changedMarks(show.marks, after.marks);
    assert.deepEqual([after.currentSeason, after.currentEpisode], c.after);
    assert.deepEqual(byEpisode(changes), c.changed);
    const written = withMarks(show.marks, datedMarks(show.marks, changes, 10));
    const undone = byEpisode(
      withMarks(written, datedMarks(written, restoredMarks(show.marks, changes), 10)),
    );
    for (const [key, state] of Object.entries(undone)) {
      assert.equal(state, c.marks[key] ?? "cleared", key);
    }
  });
}

test("an edit is dated after the one it replaces, when the clock steps back", () => {
  const stored = [{ seasonNumber: 1, episodeNumber: 1, state: "skipped" as const, updatedAt: 500 }];
  assert.equal(datedMarks(stored, stored, 100)[0].updatedAt, 501);
  assert.equal(datedMarks(stored, stored, 900)[0].updatedAt, 900);
});

test("Watched on an Up Next before the position marks it, with TMDB's id", () => {
  const show = {
    currentSeason: 1,
    currentEpisode: 2,
    marks: [{ seasonNumber: 1, episodeNumber: 1, state: "unwatched" }],
    tmdbData: {
      seasons: [
        {
          season_number: 1,
          episode_count: 2,
          episodes: [1, 2].map((n) => ({ id: n + 70, episode_number: n, air_date: "2020-01-01" })),
        },
      ],
    },
  } as unknown as Show;
  const choice = getWatchedChoice(show);
  assert.deepEqual(choice, { kind: "watched", season: 1, episode: 1, tmdbEpisodeId: 71 });
  assert.equal(getNextWatchableEpisode({ ...show, ...applyChoices(show, [choice!]) }), null);
  assert.equal(getWatchedChoice({ ...show, currentEpisode: 1, marks: [] }), null);
});
