# Watched-set model, TVmaze fallback and cross-provider reconciliation

Three changes that share a root cause: TMDB's `currentSeason`/`currentEpisode` position counter is
brittle in three real-world cases the app currently handles badly:

1. A surprise special drops between seasons (The Bear 2026: TVmaze lists as S5E1, IMDb lists as S4E11,
   TMDB hasn't surfaced it yet at the time of writing).
2. A user wants to watch a special mid-season without redirecting their "Up Next" pointer.
3. TMDB eventually catches up and re-numbers, silently shifting what "S5E1" refers to.

The position model can't represent (1)–(3) cleanly. A watched-set model can.

## Watched-set data model

New table `watched_episodes`:

```sql
CREATE TABLE watched_episodes (
  id TEXT PRIMARY KEY,
  userId TEXT NOT NULL,
  profileId TEXT NOT NULL,
  showId TEXT NOT NULL,
  seasonNumber INTEGER NOT NULL,
  episodeNumber INTEGER NOT NULL,
  -- Stable cross-provider key when available. IMDb episode IDs are
  -- the closest thing to a universal episode identifier; TMDB
  -- exposes them via /tv/{id}/season/{n}/episode/{m}/external_ids,
  -- TVmaze via the episode's externals.imdb. Brand-new episodes
  -- often lack one until IMDb's editors process the show.
  imdbEpisodeId TEXT,
  -- Provider that surfaced this episode at watch-time. Used during
  -- reconciliation to decide which numbering to trust.
  sourceProvider TEXT NOT NULL,   -- 'tmdb' | 'tvmaze'
  airDate TEXT,
  title TEXT,
  watchedAt INTEGER NOT NULL,     -- epoch milliseconds (ADR-014)
  UNIQUE (showId, seasonNumber, episodeNumber)
);
CREATE INDEX idx_watched_episodes_show ON watched_episodes (showId);
CREATE INDEX idx_watched_episodes_imdb ON watched_episodes (imdbEpisodeId) WHERE imdbEpisodeId IS NOT NULL;
```

`currentSeason`/`currentEpisode` on `shows` become **derived** state, computed from the watched-set and
the show's regular-season episode list:

```text
Up Next = min(season+episode) of regular-season episodes (season > 0) NOT in watched-set
```

Specials (season 0) and named-but-non-regular seasons are excluded from "Up Next" by default. A future
per-user toggle can change that.

## Migration

A new migration seeds `watched_episodes` from existing `currentSeason`/`currentEpisode`: for each show
row, every regular-season episode `(season, episode)` where
`season < currentSeason OR (season === currentSeason AND episode <= currentEpisode)` is inserted.
`sourceProvider = 'tmdb'`; `imdbEpisodeId` left NULL (a background backfill job can hydrate it later).

Existing `currentSeason`/`currentEpisode` columns stay on `shows` for backward compatibility with the
optimistic-update path and as a fast-path cache, but the server recomputes them from `watched_episodes`
on every read so they can't drift. Server-side helpers in `server/services/watched.ts`:

- `getNextEpisode(profileId, showId)` → `{ season, episode }` or `null` if caught up
- `getWatchedProgress(profileId, showId)` → `{ aired, watched, unwatched }`
- `markEpisodeWatched(profileId, showId, { season, episode, sourceProvider, imdbEpisodeId? })` —
  idempotent INSERT OR IGNORE
- `markWatchedThrough(profileId, showId, { season, episode })` — bulk insert every regular episode at or
  before this position

## Client helper rewrites in `src/lib/utils.ts`

- `getNextEpisodeString` — read from `show.watched` (a new field on the API response) instead of
  incrementing `currentEpisode`
- `getWatchProgress` — `aired - watched.length` instead of position arithmetic
- `isFullyWatched` — `unwatched === 0 && status !== 'Returning Series'`
- `hasNewContent` — true when `aired > watched.length` (modulo the existing notification-fatigue caveats)
- `markWatched` in `LibraryContext` — adds one episode rather than mutating position

## Update-progress modal: two-action picker

Today: pick a `(season, episode)` and Save sets `currentSeason`/`currentEpisode`.

After: same picker, two buttons:

- **Watched up to here** (preserves today's semantic — every regular-season episode at or before this
  becomes watched)
- **Just this one** (additive — marks only the picked episode watched, doesn't touch the rest)

Default highlighted button stays "Watched up to here" so the 95% case is one decision-point.

The main "Watched" button on WatchNow rows keeps doing exactly what it does today (mark
next-in-sequence), so the muscle-memory flow doesn't change.

## TVmaze advance scout

Once watched-set lands, TVmaze becomes a useful tipster for the "TMDB hasn't caught up" case. Background
job (weekly is enough — caught-up users aren't impatient):

- For each show where being watched and caught up (`isCaughtUp`), with `lastAiredDate` within 24 months:
  - Resolve the show's IMDb ID (from `tmdbData.external_ids.imdb_id`; backfill via
    `/tv/{id}/external_ids` if missing).
  - Query TVmaze `GET /lookup/shows?imdb=tt...` → `_embed=episodes` or follow-up `/shows/{id}/episodes`.
  - For each TVmaze episode whose air date is in the past and whose `(seasonNumber, episodeNumber)` is not
    already in `watched_episodes` AND not already known to TMDB's seasons array: insert a row into a new
    `tvmaze_known_episodes` table (or just bump `lastAiredDate` to trigger the existing "new content"
    badge with a flag indicating provider).
- Surface in the new-content badge as `New ep available (TVmaze)` so the user knows it's not yet
  TMDB-confirmed.

TVmaze API requires no key and has no published rate limit, but the README's "do not abuse" line warrants
weekly rather than daily.

## Cross-provider reconciliation

When TMDB eventually lists an episode that TVmaze already surfaced, reconciliation runs (during the daily
TMDB refresh):

1. For each TVmaze-sourced episode in `watched_episodes` for this show, look up its IMDb ID in TMDB's
   season-episode list (TMDB exposes IMDb IDs per episode via `external_ids`).
2. If a match is found at a **different** `(seasonNumber, episodeNumber)` than the TVmaze record stored —
   i.e. numbering shifted (The Bear special: TVmaze S5E1 → TMDB S4E11 or S0E5) — **do not silently
   re-map**. Surface a per-show prompt: "TMDB has reorganized episodes for *The Bear*. You marked S5E1
   (TVmaze: *Gary*) watched — TMDB now lists this as S4E11. Apply TMDB's numbering? [Apply / Keep TVmaze
   numbering]". On Apply, update the row's `seasonNumber`/`episodeNumber` and flip `sourceProvider` to
   `'tmdb'`.
3. If no IMDb ID is available on either side, fuzzy match on air-date (±2 days) + title similarity. If
   multiple candidates, surface the prompt.
4. If no match found at all, leave the TVmaze row in place — TMDB still hasn't caught up.

Treat TMDB as source of truth when it agrees; treat TVmaze as advance rumor when it doesn't. The prompt is
the only thing that resolves an ambiguity, and it's small and infrequent enough to be acceptable UX rather
than silent breakage.

## Rollout sequencing

Do this in three PRs so each is reviewable:

1. **Schema + helpers**: the migration, `server/services/watched.ts`, helper rewrites in `utils.ts`,
   derived `currentSeason`/`currentEpisode` on read, and tests for the helpers. UI keeps using
   `currentSeason`/`currentEpisode` as before.
2. **Update-progress modal**: two-action picker, plus the optional "include specials in chronological
   order" toggle if you want it.
3. **TVmaze fallback + reconciliation**: the new background job, the per-provider badge styling, the
   reorganization prompt.

Each PR is independently shippable. Splitting like this also lets PR #1 prove out the watched-set model
with no UX change before any user-visible behavior shifts.
