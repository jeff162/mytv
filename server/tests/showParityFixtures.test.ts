import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

import {
  getLastWatchedEpisodeString,
  getLibraryBadgeStatus,
  getNextEpisodeString,
  getUpcomingSeason,
  getWatchProgress,
  hasAiredSeasonData,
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
import { getShowsToRestoreOnReactivation } from "../../src/lib/sourceReactivation";
import type { Show, Source } from "../../src/lib/types";

type Expected = {
  availableNow: boolean;
  newRelease: boolean;
  libraryBucket: "active" | "suspended" | "archived";
  nextEpisode: string | null;
  lastWatched: string;
  caughtUp: boolean;
  fullyWatched: boolean;
  upcomingSeason: { season: number; status: string } | null;
  libraryBadge: string;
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
    active: string[];
    suspendedGroups: Array<{ name: string; shows: string[] }>;
    archived: { finishedEarly: string[]; completed: string[] };
  };
};

type FixtureSource = LibraryFixture["sources"][number];

type ReactivationFixture = {
  sources: FixtureSource[];
  reactivate: string;
  shows: Array<Record<string, unknown> & { id: string }>;
  expected: {
    restored: Array<{ id: string; badge: "season" | "episode"; season?: number; count?: number }>;
  };
};

type Fixture = {
  cases: FixtureCase[];
  archive: { cases: Array<{ id: string; show: Record<string, unknown>; expected: string }> };
  availableNowOrder: string[];
  library: LibraryFixture;
  reactivation: ReactivationFixture;
};

const fixture = JSON.parse(
  readFileSync(new URL("../../test/fixtures/show-parity.json", import.meta.url), "utf8"),
) as Fixture;

function asShow(input: Record<string, unknown>, id: string): Show {
  return {
    id,
    title: input.title as string,
    service: (input.service as string | null | undefined) ?? null,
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
    comments: null,
    lastWatchedAt: (input.lastWatchedAt as number | undefined) ?? null,
  };
}

function isAvailableNow(show: Show, sourceSuspended: boolean) {
  if (show.isArchived || sourceSuspended || show.status !== "watching") return false;
  return !(getWatchProgress(show).unwatched === 0 && hasAiredSeasonData(show));
}

function libraryBucket(show: Show, sourceSuspended: boolean) {
  if (show.isArchived) return "archived";
  if (sourceSuspended) return "suspended";
  return "active";
}

for (const fixtureCase of fixture.cases) {
  test(`show parity fixture: ${fixtureCase.id}`, () => {
    const show = asShow(fixtureCase.show, fixtureCase.id);
    const availableNow = isAvailableNow(show, fixtureCase.sourceSuspended);
    const newRelease =
      !availableNow &&
      !(show.isArchived && show.status === "archived") &&
      (fixtureCase.sourceSuspended
        ? !!hasNewContentSince(show, fixtureCase.suspendedSince)
        : !!hasNewContent(show));
    const upcoming = getUpcomingSeason(show);

    assert.equal(availableNow, fixtureCase.expected.availableNow);
    assert.equal(newRelease, fixtureCase.expected.newRelease);
    assert.equal(
      libraryBucket(show, fixtureCase.sourceSuspended),
      fixtureCase.expected.libraryBucket,
    );
    assert.equal(getNextEpisodeString(show), fixtureCase.expected.nextEpisode);
    assert.equal(getLastWatchedEpisodeString(show), fixtureCase.expected.lastWatched);
    assert.equal(isCaughtUp(show), fixtureCase.expected.caughtUp);
    assert.equal(isFullyWatched(show), fixtureCase.expected.fullyWatched);
    const hasNew = fixtureCase.sourceSuspended
      ? !!hasNewContentSince(show, fixtureCase.suspendedSince)
      : !!hasNewContent(show);
    assert.equal(getLibraryBadgeStatus(show, hasNew), fixtureCase.expected.libraryBadge);
    assert.deepEqual(
      upcoming == null ? null : { season: upcoming.seasonNumber, status: upcoming.status },
      fixtureCase.expected.upcomingSeason,
    );
  });
}

for (const archiveCase of fixture.archive.cases) {
  test(`show parity archive fixture: ${archiveCase.id}`, () => {
    const show = asShow(archiveCase.show, archiveCase.id);
    assert.equal(isFullyWatched(show) ? "completed" : "archived", archiveCase.expected);
  });
}

test("show parity fixture: available-now ordering", () => {
  const orderedIds = fixture.cases
    .map((fixtureCase) => ({
      id: fixtureCase.id,
      show: asShow(fixtureCase.show, fixtureCase.id),
      sourceSuspended: fixtureCase.sourceSuspended,
    }))
    .filter(({ show, sourceSuspended }) => isAvailableNow(show, sourceSuspended))
    .sort((a, b) => {
      const aTime = a.show.lastWatchedAt ?? a.show.createdAt ?? 0;
      const bTime = b.show.lastWatchedAt ?? b.show.createdAt ?? 0;
      return bTime - aTime;
    })
    .map(({ id }) => id);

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

test("show parity fixture: library membership and ordering", () => {
  const { library } = fixture;
  const sources = asSources(library.sources);
  const shows = annotateShows(
    library.shows.map((show) => asShow(show, show.id)),
    sources,
  );
  const ids = (list: Show[]) => list.map((show) => show.id);
  const buckets = libraryBuckets(shows);

  assert.deepEqual(ids(sortByTitle(buckets.active)), library.expected.active);
  assert.deepEqual(
    groupSuspendedShows(buckets.suspended, sources).map((group) => ({
      name: group.name,
      shows: ids(group.shows),
    })),
    library.expected.suspendedGroups,
  );
  const archived = groupArchivedShows(buckets.archived);
  assert.deepEqual(
    { finishedEarly: ids(archived.finishedEarly), completed: ids(archived.completed) },
    library.expected.archived,
  );
});

test("show parity fixture: shows restored when a source is turned back on", () => {
  const { reactivation } = fixture;
  const sources = asSources(reactivation.sources);
  const source = sources.find((candidate) => candidate.id === reactivation.reactivate);
  assert.ok(source);
  const shows = reactivation.shows.map((show) => asShow(show, show.id));

  const restored = getShowsToRestoreOnReactivation(shows, sources, source).map(
    ({ show, badge }) => ({
      id: show.id,
      badge: badge.type,
      ...(badge.type === "season" ? { season: badge.season } : { count: badge.count }),
    }),
  );

  assert.deepEqual(restored, reactivation.expected.restored);
});
