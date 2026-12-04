import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

import {
  getCardSpecialCount,
  getLastWatchedEpisodeString,
  getProgressOpening,
  getRemainingCount,
  getWatchedRecord,
  getLibraryBadgeStatus,
  getNextEpisodeString,
  getWatchedProgressUpdate,
  hasNewContent,
  hasNewContentSince,
  isCaughtUp,
  isFullyWatched,
} from "../../src/lib/utils";
import {
  annotateShows,
  groupArchivedShows,
  groupSuspendedShows,
  libraryBuckets,
  sortByTitle,
} from "../../src/lib/libraryGroups";
import {
  caughtUpGroups,
  isAvailableNow,
  newReleaseEpisode,
  sortAvailableNow,
} from "../../src/lib/watchNowSections";
import { getUpcoming, upcomingText, type Upcoming } from "../../src/lib/upcoming";
import type { AnnotatedShow, LibraryBucket } from "../../src/lib/libraryGroups";
import type { Show, Source } from "../../src/lib/types";

type Expected = {
  availableNow: boolean;
  newRelease: boolean;
  libraryBucket: LibraryBucket;
  nextEpisode: string | null;
  lastWatched: string;
  caughtUp: boolean;
  fullyWatched: boolean;
  upcoming: Upcoming | null;
  libraryBadge: string;
  afterWatched: Pick<Show, "currentSeason" | "currentEpisode" | "status">;
  specials?: number;
  watchedRecords?: Record<string, unknown>;
  remaining: number;
  opensAt: { season: number; episode: number | null };
};

type FixtureCase = {
  id: string;
  show: Record<string, unknown>;
  sourceSuspended: boolean;
  suspendedSince?: number;
  expected: Expected;
};

type LibraryFixture = {
  sources: Array<{
    id: string;
    name: string;
    isActive: boolean;
    suspendedAt?: number;
    aliasForSourceId?: string;
    providedBySourceId?: string;
  }>;
  shows: Array<Record<string, unknown> & { id: string }>;
  expected: {
    wantToWatch: string[];
    watching: string[];
    suspendedGroups: Array<{ name: string; shows: string[] }>;
    archive: { finishedEarly: string[]; completed: string[] };
  };
};

type FixtureSource = LibraryFixture["sources"][number];

type Fixture = {
  cases: FixtureCase[];
  archive: { cases: Array<{ id: string; show: Record<string, unknown>; expected: string }> };
  availableNowOrder: string[];
  caughtUp: Pick<LibraryFixture, "sources" | "shows"> & {
    today: string;
    expected: Record<string, string[]>;
  };
  upcoming: {
    today: string;
    cases: Array<{
      id: string;
      show: Record<string, unknown>;
      expected: Upcoming | null;
      text: string | null;
    }>;
  };
  library: LibraryFixture;
};

const fixture = JSON.parse(
  readFileSync(new URL("../../test/fixtures/show-parity.json", import.meta.url), "utf8"),
) as Fixture;

function asShow(input: Record<string, unknown>, id: string): Show {
  return {
    id,
    title: input.title as string,
    service: (input.service as string | null | undefined) ?? null,
    mediaType: (input.mediaType as Show["mediaType"] | undefined) ?? "tv",
    tmdbId: null,
    currentSeason: input.currentSeason as number,
    currentEpisode: input.currentEpisode as number,
    status: input.status as Show["status"],
    posterUrl: null,
    nextEpisodeReleaseDate: null,
    lastAiredDate: (input.lastAiredDate as string | undefined) ?? null,
    totalSeasons: (input.totalSeasons as number | undefined) ?? null,
    totalEpisodes: null,
    tmdbData: (input.tmdbData as Show["tmdbData"]) ?? null,
    isArchived: input.isArchived ? 1 : 0,
    lastAcknowledgedEpisode: (input.lastAcknowledgedEpisode as string | undefined) ?? null,
    rating: null,
    suggestToOthers: 0,
    comments: null,
    lastWatchedAt: (input.lastWatchedAt as number | undefined) ?? null,
    createdAt: input.createdAt as number | undefined,
    marks: input.marks as Show["marks"],
    watchingSpecials: input.watchingSpecials ? 1 : 0,
  };
}

function annotated(fixtureCase: FixtureCase): AnnotatedShow {
  return {
    ...asShow(fixtureCase.show, fixtureCase.id),
    isSuspended: fixtureCase.sourceSuspended,
    suspendedSince: fixtureCase.sourceSuspended ? (fixtureCase.suspendedSince ?? null) : null,
  };
}

function libraryBucket(show: AnnotatedShow) {
  const held = Object.entries(libraryBuckets([show])).filter(([, shows]) => shows.length > 0);
  assert.equal(held.length, 1, "a title is in exactly one bucket");
  return held[0][0];
}

for (const fixtureCase of fixture.cases) {
  test(`show parity fixture: ${fixtureCase.id}`, () => {
    const show = annotated(fixtureCase);
    const availableNow = isAvailableNow(show);
    const newRelease = !!newReleaseEpisode(show);

    assert.equal(availableNow, fixtureCase.expected.availableNow);
    assert.equal(newRelease, fixtureCase.expected.newRelease);
    assert.equal(libraryBucket(show), fixtureCase.expected.libraryBucket);
    assert.equal(getNextEpisodeString(show), fixtureCase.expected.nextEpisode);
    assert.equal(getLastWatchedEpisodeString(show), fixtureCase.expected.lastWatched);
    assert.equal(isCaughtUp(show), fixtureCase.expected.caughtUp);
    assert.equal(isFullyWatched(show), fixtureCase.expected.fullyWatched);
    const hasNew = fixtureCase.sourceSuspended
      ? !!hasNewContentSince(show, fixtureCase.suspendedSince)
      : !!hasNewContent(show);
    assert.equal(getLibraryBadgeStatus(show, hasNew), fixtureCase.expected.libraryBadge);
    assert.deepEqual(getUpcoming(show), fixtureCase.expected.upcoming);
    assert.deepEqual(getWatchedProgressUpdate(show), fixtureCase.expected.afterWatched);
    assert.equal(getCardSpecialCount(show), fixtureCase.expected.specials ?? 0);
    assert.deepEqual(getProgressOpening(show), fixtureCase.expected.opensAt);
    assert.deepEqual(getWatchedRecord(show), fixtureCase.expected.watchedRecords ?? {});
    assert.equal(getRemainingCount(show), fixtureCase.expected.remaining);
  });
}

for (const archiveCase of fixture.archive.cases) {
  test(`show parity archive fixture: ${archiveCase.id}`, () => {
    const show = asShow(archiveCase.show, archiveCase.id);
    assert.equal(isFullyWatched(show) ? "completed" : "archived", archiveCase.expected);
  });
}

test("show parity fixture: available-now ordering", () => {
  const orderedIds = sortAvailableNow(fixture.cases.map(annotated).filter(isAvailableNow)).map(
    ({ id }) => id,
  );

  assert.deepEqual(orderedIds, fixture.availableNowOrder);
});

function asSources(list: FixtureSource[]): Source[] {
  return list.map((source) => ({
    id: source.id,
    name: source.name,
    type: "streaming",
    isActive: source.isActive ? 1 : 0,
    networkName: null,
    aliasForSourceId: source.aliasForSourceId ?? null,
    providedBySourceId: source.providedBySourceId ?? null,
    suspendedAt: source.suspendedAt ?? null,
  }));
}

test("show parity fixture: caught-up groups", () => {
  const { today, sources, shows, expected } = fixture.caughtUp;
  const groups = caughtUpGroups(
    annotateShows(
      shows.map((show) => ({
        ...asShow(show, show.id),
        nextEpisodeReleaseDate: (show.nextEpisodeReleaseDate as string | undefined) ?? null,
      })),
      asSources(sources),
    ),
    today,
  );
  const ids = Object.entries(groups).map(([key, list]) => [key, list.map((show) => show.id)]);
  assert.deepEqual(Object.fromEntries(ids), expected);
});

for (const { id, show: input, expected, text } of fixture.upcoming.cases) {
  test(`show parity upcoming fixture: ${id}`, () => {
    const show = asShow(input, id);
    assert.deepEqual(getUpcoming(show, fixture.upcoming.today), expected);
    assert.equal(upcomingText(show, fixture.upcoming.today), text);
  });
}

test("show parity fixture: library membership and ordering", () => {
  const { library } = fixture;
  const sources = asSources(library.sources);
  const shows = annotateShows(
    library.shows.map((show) => asShow(show, show.id)),
    sources,
  );
  const ids = (list: Show[]) => list.map((show) => show.id);
  const buckets = libraryBuckets(shows);

  assert.deepEqual(ids(sortByTitle(buckets.wantToWatch)), library.expected.wantToWatch);
  assert.deepEqual(ids(sortByTitle(buckets.watching)), library.expected.watching);
  assert.deepEqual(
    groupSuspendedShows(buckets.suspended, sources).map((group) => ({
      name: group.name,
      shows: ids(group.shows),
    })),
    library.expected.suspendedGroups,
  );
  const archived = groupArchivedShows(buckets.archive);
  assert.deepEqual(
    { finishedEarly: ids(archived.finishedEarly), completed: ids(archived.completed) },
    library.expected.archive,
  );
});
