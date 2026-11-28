# Movies

Track movies as well as TV shows. Search, movie details, Watch Now's Movies view and watching a movie
into the Archive are in: see
[architecture.md → Titles: TV and movies](../architecture.md#titles-tv-and-movies). What is left is
the last slice, in both clients: recommendations, sharing, the page filter's Type group, and the wording
on screens that hold both kinds.

## Recommendations and sharing

- Recommendations can be movies, carry a badge like search results, and Accept puts a movie on Watch Now
  under Movies.
- Shares carry the media type with each title, and the repeat-send check and import preview match on
  the pair.
- The page filter's Type group (TV, Movies, Both) applies on Library Archive and Recs, the two lists
  that hold both kinds. It is left off Watch Now, which has its own Shows / Movies selector, and off
  Library Active and Suspended, which hold only shows. Like the other groups, it is hidden where it does
  not apply and keeps its setting there; add its cases to `test/fixtures/page-filter.json`.

## Copy

Wording changes only where a screen can hold both kinds: search ("Add Show" becomes "Add Title"), Recs
and the Library Archive. Library Active and Suspended keep "show", because they only ever hold shows.
The archive and Notes dialogs already say "movie" for a movie, and a watched movie's Archive card shows
a Movie badge in place of a service and position.
