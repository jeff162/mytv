# TVmaze as an early source, and renumbering

TMDB can be late to list an episode, most often a surprise special, and can renumber one afterwards. The Bear
in 2026 had both: TVmaze listed a special as S5E1 and IMDb as S4E11 before TMDB had it at all. TVmaze can say
early that there is something to watch, and the numbers then need reconciling.

Episode marks ([architecture.md](../architecture.md#episode-marks)) are what make an episode outside TMDB's
numbering something the user can watch.

## Advance notice

A background job, weekly, because caught-up users are not impatient. TVmaze needs no key and publishes no
rate limit, and asks not to be abused. For each show being watched and caught up (`isCaughtUp`), with a
`lastAiredDate` in the last 24 months:

- Resolve the show's IMDb id (`tmdbData.external_ids.imdb_id`, or TMDB's `/tv/{id}/external_ids`).
- Ask TVmaze: `GET /lookup/shows?imdb=tt...`, then `/shows/{id}/episodes`.
- Record each aired episode TMDB's seasons do not list, in a table of its own (`tvmaze_known_episodes`).
- Say so as `New ep available (TVmaze)`, so the user knows TMDB has not confirmed it.

## Renumbering

When TMDB lists an episode TVmaze surfaced, the daily refresh matches the two:

1. By IMDb id, which TMDB has for each episode in its `external_ids`. New episodes often have none yet.
2. Without one on both sides, by air date (within two days) and similar title.
3. With no match, the TVmaze episode stays, since TMDB still has not caught up.

**A match at another number is not applied silently**, because it changes what the user's position or mark
refers to. The show asks: "TMDB has reorganized episodes for _The Bear_. You marked S5E1 (TVmaze: _Gary_)
watched, and TMDB now lists it as S4E11. Apply TMDB's numbering?" with Apply and Keep. So does more than one
candidate. TMDB is the source of truth where it agrees, and TVmaze an advance rumor where it does not.

The same question serves TMDB renumbering its own episodes, found by the TMDB episode id a mark records.

## Open

- The job is written for the server, and Flutter has to work without one: whether it runs the job itself or
  goes without early notice.
- A position moved by a renumbering records no episode id, so only marks can be matched by it.
- Whether TMDB keeps an episode's id when it renumbers it has to be checked before relying on the id a mark
  records.
