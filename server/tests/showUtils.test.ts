import assert from 'node:assert/strict';
import test from 'node:test';

import { getNextEpisodeString, getWatchProgress, getWatchedProgressUpdate, hasNewContent } from '../../src/lib/utils';
import type { Show } from '../../src/lib/types';

const baseShow: Show = {
  id: 'show-1',
  title: 'Scheduled Show',
  service: 'Streaming',
  tmdbId: 101,
  currentSeason: 1,
  currentEpisode: 5,
  status: 'watching',
  posterUrl: null,
  nextEpisodeReleaseDate: null,
  lastAiredDate: null,
  totalSeasons: 1,
  totalEpisodes: 7,
  tmdbData: null,
  isArchived: 0,
  lastAcknowledgedEpisode: null,
  rating: null,
  comments: null,
  lastWatchedAt: null,
};

test('future-dated episode rows do not count as available content', () => {
  const show: Show = {
    ...baseShow,
    tmdbData: {
      status: 'Returning Series',
      seasons: [
        {
          season_number: 1,
          episode_count: 7,
          air_date: '2026-01-01',
          episodes: [
            ...Array.from({ length: 5 }, (_, index) => ({
              episode_number: index + 1,
              air_date: '2026-01-01',
            })),
            { episode_number: 6, air_date: '2099-01-01' },
            { episode_number: 7, air_date: '2099-01-08' },
          ],
        },
      ],
    },
  };

  assert.deepEqual(getWatchProgress(show), {
    aired: 5,
    watched: 5,
    unwatched: 0,
  });
  assert.equal(getNextEpisodeString(show), null);
  assert.equal(hasNewContent(show), false);
  assert.deepEqual(getWatchedProgressUpdate(show), {
    currentSeason: 1,
    currentEpisode: 5,
    status: 'caught-up',
  });
});

test('aired episode rows become available content', () => {
  const show: Show = {
    ...baseShow,
    tmdbData: {
      status: 'Returning Series',
      seasons: [
        {
          season_number: 1,
          episode_count: 7,
          air_date: '2026-01-01',
          episodes: [
            ...Array.from({ length: 6 }, (_, index) => ({
              episode_number: index + 1,
              air_date: '2026-01-01',
            })),
            { episode_number: 7, air_date: '2099-01-08' },
          ],
        },
      ],
    },
  };

  assert.deepEqual(getWatchProgress(show), {
    aired: 6,
    watched: 5,
    unwatched: 1,
  });
  assert.equal(getNextEpisodeString(show), 'S1 E6');
  assert.equal(!!hasNewContent(show), true);
  assert.deepEqual(getWatchedProgressUpdate(show), {
    currentSeason: 1,
    currentEpisode: 6,
    status: 'caught-up',
  });
});
