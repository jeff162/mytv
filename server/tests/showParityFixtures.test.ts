import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';

import {
  getLastWatchedEpisodeString,
  getNextEpisodeString,
  getUpcomingSeason,
  getWatchProgress,
  hasAiredSeasonData,
  hasNewContent,
  hasNewContentSince,
  isCaughtUp,
  isFullyWatched,
} from '../../src/lib/utils';
import type { Show } from '../../src/lib/types';

type Expected = {
  availableNow: boolean;
  newRelease: boolean;
  libraryBucket: 'active' | 'suspended' | 'archived';
  nextEpisode: string | null;
  lastWatched: string;
  caughtUp: boolean;
  fullyWatched: boolean;
  upcomingSeason: { season: number; status: string } | null;
};

type FixtureCase = {
  id: string;
  show: Record<string, unknown>;
  sourceSuspended: boolean;
  suspendedSince?: string;
  expected: Expected;
};

type Fixture = {
  cases: FixtureCase[];
  availableNowOrder: string[];
};

const fixture = JSON.parse(
  readFileSync(new URL('../../test/fixtures/show-parity.json', import.meta.url), 'utf8'),
) as Fixture;

function asShow(input: Record<string, unknown>, id: string): Show {
  return {
    id,
    title: input.title as string,
    service: null,
    tmdbId: null,
    currentSeason: input.currentSeason as number,
    currentEpisode: input.currentEpisode as number,
    status: input.status as Show['status'],
    posterUrl: null,
    nextEpisodeReleaseDate: null,
    lastAiredDate: (input.lastAiredDate as string | undefined) ?? null,
    totalSeasons: null,
    totalEpisodes: null,
    tmdbData: (input.tmdbData as Show['tmdbData']) ?? null,
    isArchived: input.isArchived ? 1 : 0,
    lastAcknowledgedEpisode: null,
    rating: null,
    comments: null,
    lastWatchedAt: (input.lastWatchedAt as string | undefined) ?? null,
  };
}

function isAvailableNow(show: Show, sourceSuspended: boolean) {
  if (show.isArchived || sourceSuspended || show.status !== 'watching') return false;
  return !(getWatchProgress(show).unwatched === 0 && hasAiredSeasonData(show));
}

function libraryBucket(show: Show, sourceSuspended: boolean) {
  if (show.isArchived) return 'archived';
  if (sourceSuspended) return 'suspended';
  return 'active';
}

for (const fixtureCase of fixture.cases) {
  test(`show parity fixture: ${fixtureCase.id}`, () => {
    const show = asShow(fixtureCase.show, fixtureCase.id);
    const availableNow = isAvailableNow(show, fixtureCase.sourceSuspended);
    const newRelease = !availableNow
      && !(show.isArchived && show.status === 'archived')
      && (fixtureCase.sourceSuspended
        ? !!hasNewContentSince(show, fixtureCase.suspendedSince)
        : !!hasNewContent(show));
    const upcoming = getUpcomingSeason(show);

    assert.equal(availableNow, fixtureCase.expected.availableNow);
    assert.equal(newRelease, fixtureCase.expected.newRelease);
    assert.equal(libraryBucket(show, fixtureCase.sourceSuspended), fixtureCase.expected.libraryBucket);
    assert.equal(getNextEpisodeString(show), fixtureCase.expected.nextEpisode);
    assert.equal(getLastWatchedEpisodeString(show), fixtureCase.expected.lastWatched);
    assert.equal(isCaughtUp(show), fixtureCase.expected.caughtUp);
    assert.equal(isFullyWatched(show), fixtureCase.expected.fullyWatched);
    assert.deepEqual(
      upcoming == null
        ? null
        : { season: upcoming.seasonNumber, status: upcoming.status },
      fixtureCase.expected.upcomingSeason,
    );
  });
}

test('show parity fixture: available-now ordering', () => {
  const orderedIds = fixture.cases
    .map((fixtureCase) => ({
      id: fixtureCase.id,
      show: asShow(fixtureCase.show, fixtureCase.id),
      sourceSuspended: fixtureCase.sourceSuspended,
    }))
    .filter(({ show, sourceSuspended }) => isAvailableNow(show, sourceSuspended))
    .sort((a, b) => {
      const aTime = new Date(a.show.lastWatchedAt || a.show.createdAt || 0).getTime();
      const bTime = new Date(b.show.lastWatchedAt || b.show.createdAt || 0).getTime();
      return bTime - aTime;
    })
    .map(({ id }) => id);

  assert.deepEqual(orderedIds, fixture.availableNowOrder);
});
