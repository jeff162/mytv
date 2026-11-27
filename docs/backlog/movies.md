# Movies

Track movies as well as TV shows. When a friend recommends a movie today there is nowhere to put it:
TMDB search in both clients asks only for TV (`/search/tv`), and every show is fetched from `/tv/...`.

This is larger than a search change, because the show model and Watch Now are built around episodes:
the season/episode position, the Watched button stepping to the next episode, "caught up", Available
Now meaning an aired episode is left, and New Releases meaning a new episode or season. A movie has
none of those, so it needs its own place in the UI as well as a type in the data.

It adds a Type group to the [page filter](../architecture.md#page-filter). Everything here lands in both clients.

## Data

- **A `mediaType` column (`tv` or `movie`) on shows and on recommendations.** Movies stay in the `shows`
  table rather than a new one or a rename: they share the poster, notes, rating, recommenders, archive
  and sync handling, and renaming the table would touch everything for no change in behavior.
- **A title is identified by `mediaType` and `tmdbId` together.** TMDB numbers movies and TV separately,
  so TV 1234 and movie 1234 are unrelated. Matching on `tmdbId` alone would merge them, so every
  comparison changes to the pair: the library duplicate check in search, Accept, share-code import,
  household inbox accept, the sent and received records, sync, backup restore, and the shared parity
  fixture.
- **Older data reads as `tv`.** Rows get `tv` in the migration, and a share code, inbox send or backup
  with no media type is TV, because nothing before this could hold a movie. Bump
  `BACKUP_FORMAT_VERSION` with a step in `BACKUP_FORMAT_UPGRADES` and Flutter's restore.
- **Movie details** come from `/movie/:id` with its release dates and `/movie/:id/watch/providers`. The
  season and episode fields are unused for a movie. The daily refresh in
  [tmdb-usage.md](tmdb-usage.md) covers movies too; their details rarely change after release, but their
  providers do.

## Search

Add Show and Add Recommendation search TV and movies together with TMDB's `/search/multi`, dropping the
`person` results it also returns. It ranks both kinds in one list, which two separate searches would
not. Each result carries a TV or Movie badge and its year, so a remake or a series and its film can be
told apart.

## Where movies live

A movie is one item, so it has one home at each stage rather than appearing on both Watch Now and
Library Active:

- **Not watched yet: Watch Now**, under a **Shows | Movies** selector like the Library's tab control.
  The Movies view has three sections:
  - **Available**: included on one of your active sources (see _Availability_).
  - **Elsewhere**: released, but only to rent or buy, or not streaming on a source you have.
  - **Coming**: not released yet.
- **Watched: the Library Archive**, which lists shows and movies together. Watched opens the archive
  dialog, as archiving a finished show does. Unarchive returns the movie to Watch Now.

Library Active and Suspended stay shows-only. A movie on a suspended source is not Available, which the
availability rules already give.

"Released" means the digital release date from TMDB's release dates, not the theatrical one, because a
movie only in cinemas is not something you can watch from the app's sources.

## Availability

TMDB's watch-provider data (from JustWatch) lists each provider for the region by kind: included with a
subscription (`flatrate`), free, free with ads, rent, or buy. That is enough to say:

- **"On Netflix"** when an included, free or ads provider matches one of your active sources, matched
  with the same carrier and alias rules shows use;
- **"Rent on Apple TV"** (or buy) when only those exist;
- **"Not streaming"** when there are no providers for the region.

What the data cannot tell is the user's plan, such as whether a title on Prime needs a paid channel. The
movie's notes cover that: the user writes "$3.99 on Prime" when they look it up. The data can also lag
reality by a few days.

TMDB's terms require crediting JustWatch wherever its provider data is shown. Neither client does today,
for shows either, so add the credit with this work.

Shows pick one provider into `service` when added and the user can change it. A movie's availability
is computed from all its providers each time instead, because its value is answering "can I watch this
now" as providers change, not recording where you watch it.

## Cards

A movie card follows the show card layout agreed in
[ui-patterns.md → Show card actions](../ui-patterns.md#show-card-actions):

- **The availability line takes the progress line's place.** Tapping it lists every provider by kind.
- **The pencil opens the Notes dialog.**
- **Watched** opens the archive dialog and moves the movie to the Archive.
- **Delete** goes in the Notes dialog, since Watch Now cards have no delete rail and adding one only for
  movies would make the two kinds of card differ.

## Recommendations and sharing

- Recommendations can be movies, carry a badge like search results, and Accept puts a movie on Watch Now
  under Movies.
- Shares carry the media type with each title, and the repeat-send check and import preview match on
  the pair.
- The page filter's Type group (TV, Movies, Both) applies on Library Archive and Recs, the two lists
  that hold both kinds. It is left off Watch Now, which has its own Shows / Movies selector, and off
  Library Active and Suspended, which hold only shows. Like the other groups, it is hidden where it does
  not apply and keeps its setting there; add its cases to `test/fixtures/page-filter.json`.

## Questions to settle

- **Order within the Movies sections:** most recently added first, or by release date in Coming?
- **Marking a newly available movie:** a movie moving from Coming or Elsewhere to Available is the
  movie's version of a new release. A NEW strip for a week, as Available Now shows use, would need the
  date it became available kept on the row, because providers are refreshed, not logged.
- **Copy:** pages and dialogs that say "show" when they mean either kind ("No shows marked as currently
  watching", "Add Show"). Decide which become "title" or name both, and which stay because they only
  ever hold shows.
