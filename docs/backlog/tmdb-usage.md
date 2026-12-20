# TMDB Usage

What remains of making every client and the server call TMDB in a deliberate, bounded way. How it is called
today is in [TMDB data is stored, not looked up](../architecture.md#tmdb-data-is-stored-not-looked-up).

## Find on TMDB for shows and recommendations entered by hand

A show or recommendation entered by hand (offline, or when search found nothing) has no TMDB id, which
leaves it short of what TMDB-backed rows get:

- A show without TMDB data has no episode list, so Watch Now offers its next episode by position alone,
  and it never becomes caught up or shows new episodes unless its user sets that (the shared fixture's
  `manual-show-without-tmdb-data` holds both clients to this).
- A recommendation typed in without picking a suggestion has no poster or details line, and accepting
  it cannot fetch TMDB details for the new show.

A "Find on TMDB" action on such cards would open search with the title filled in; picking the match
fills in the TMDB id, details and poster and keeps the progress, rating and comments. It needs its own
design first: it is a user edit that syncs (and so can conflict with an edit on another device),
backup merges match shows by TMDB id, and the match may already be in the library, which would make
two copies of one show.
