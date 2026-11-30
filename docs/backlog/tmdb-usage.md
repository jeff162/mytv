# TMDB Usage

Make every client and the server call TMDB in a deliberate, bounded way: refresh at most once a day per
profile unless the user asks, share work instead of repeating it, and never let a slow TMDB answer look
like the household server going offline.

Deferred because it is not a parity issue, but it is user-visible: on the first web load of the day the
web app reports the server offline and then back online a few seconds later (see the first problem
below).

## Where TMDB is called today

Server (`server/services/tmdb.ts` is the only place that reaches `api.themoviedb.org`):

- `POST /api/shows/refresh` refreshes every show and movie with a TMDB id in the profile, and its
  recommendations. Shows are done one at a time, each with one request for the details with providers
  appended, then one for each season needed for episode dates (`episodeDateSeasonTargets`, at most
  four). A movie is one request, with its release dates and providers appended. It refreshes on every
  call.
- `GET /api/tmdb/search`, `GET /api/tmdb/show/:id`, `GET /api/tmdb/show/:id/season/:season`,
  `POST /api/search` and `GET /api/search/:mediaType/:tmdbId` answer the web's Add Title and Update
  Progress dialogs live.
- `POST /api/recommendations/:id/details` fills a recommendation's details the first time its card
  shows.
- `/api/image-proxy` fetches posters from `image.tmdb.org` once and caches them on disk.

Web client:

- Runs the refresh about 1.5 s after Watch Now loads, or on a pull to refresh, when the profile has not
  had today's (`dailyRefresh.ts`, recorded in browser storage), and whenever Settings' Refresh is pressed.
- Add Title's confirm step reads the chosen season's episodes from the result's details when they hold
  them, and asks TMDB only for other seasons. Enter on text whose suggestions are already shown opens
  the first by id instead of searching again (Flutter's Add Title does the same with its own rule).
- Update Progress fetches the show's details from TMDB every time it opens (one request, without
  episode dates), though the stored `tmdbData` probably already holds the seasons. Reading the stored seasons would follow
  [TMDB data is stored, not looked up](../architecture.md#tmdb-data-is-stored-not-looked-up) and let
  the dialog work offline. Flutter already reads the stored seasons, and fetches a season's episodes
  only when the stored data has just a count.

Flutter:

- Calls TMDB directly with the device's own key (see
  [key provisioning](../architecture.md#tmdb-key-provisioning-for-native-clients)), so it works without
  a server. Its daily `tmdb-refresh` task (one per profile) and Settings Refresh refresh the device's own copy of every
  show and recommendation, one show at a time, with the same requests per show as the server. A title
  TMDB no longer knows is skipped; a rate limit, refused key, TMDB failure or lost connection stops the
  refresh, and a failed refresh waits 15 minutes before the scheduler tries again.
  `RecommendationDetailsFiller` fills missing card details, and the web's cards do the same; both skip
  a fill already running and wait 5 minutes after a failed one.
- `SyncClient.refreshShowsMetadata` calls the server's refresh but nothing uses it.

## Problems

- **A slow refresh looks like the server going offline (web).** `fetchWithAuth` aborts any request
  after 5 s and treats the abort as the server being unreachable. A refresh of a real library takes
  longer, so the web switches to offline mode, and because the refresh is a POST it is queued ("Action
  saved to device"). The 5 s ping finds the server, the queue replays the refresh ("Changes synced!"),
  and the server runs the whole refresh a second time. The replay times out after 6 s, so a slow second
  run sends the client back to offline and queues it again. Meanwhile any edit the user makes is queued
  instead of sent.
- **The server refreshes whenever asked.** It keeps no record of when it last refreshed, so each
  browser, tab, replay and Refresh tap repeats the full set of TMDB calls, and two requests at once run
  two refreshes side by side.
- **The same show is fetched once per profile.** Profiles in one household often share shows, and each
  profile's refresh fetches them again.
- **No limits or backoff.** Neither the server nor Flutter limits how many TMDB requests run at once,
  and the server does not slow down when TMDB answers 429 (too many requests). Flutter stops a refresh
  on a 429 and waits before the next try, but does not read `Retry-After`. Flutter's TMDB requests have
  no timeout.

## Direction

1. **Server: refresh at most once a day per profile.** Record when each profile was last refreshed. A
   request on a day already refreshed answers straight away that it is done (with no TMDB calls). A
   request that arrives while a refresh is running waits for that run instead of starting another.
2. **Manual refresh skips the daily check, with a short minimum gap**, because someone pressing
   Refresh wants fresh air dates, but repeated taps should not repeat the work.
3. **Web: a refresh is not a queued change.** Send it with `queueOffline: false` and a timeout long
   enough for a refresh; a refresh missed offline is covered by the next one.
4. **Web: a timeout alone does not mean offline.** On a timeout, ping the server (the existing
   `checkServerPing`) before switching to offline mode; a request that fails outright still switches
   straight away.
5. **One TMDB client with a concurrency limit and 429 handling** (wait for `Retry-After`) on the
   server, and a timeout on Flutter's requests.
6. **Optional: share TMDB answers across profiles**, keyed by TMDB id and kept for the day, so a show
   in several profiles is fetched once.
7. **Web Update Progress reads the stored seasons** instead of asking TMDB each time it opens.
8. **One request per show**, as under [One request per show](#one-request-per-show).
9. **Refresh only what needs it**, once settled: see
   [What a refresh should cover](#what-a-refresh-should-cover).

### One request per show

A show takes up to five requests because its details list each season's episode count but not the
episodes' dates, which the app needs to tell what has aired. Those come from one more request per season
(`episodeDateSeasonTargets` on the server, `_episodeDateSeasonTargets` in Flutter, each at most four). A
season that does not exist, such as the one after the latest, costs a request too.

TMDB's `append_to_response` can carry seasons in the details request, beside the providers already
there: `/tv/123?append_to_response=watch/providers,season/4,season/5`, up to 20 sections.

- **A show in the library** takes one request. Choose its seasons from the stored details and the user's
  position, plus the season after the last one known, in case it was announced since.
- **Check the answer with the existing season rule**, and make one more request, with the missing seasons
  appended, when it wants any not asked for.
- **A show being added** takes at most two, because there are no stored seasons to choose from.
- **The limit of four seasons can go.** It can drop the upcoming season, which is added last.
- **Keep only the episode fields stored today** from the appended seasons, whose cast and crew are large.

Before building it, confirm with a real call that a season that does not exist is left out of the answer
rather than failing the whole request, and that the limit is still 20. Neither has been tested. This
lowers the number of requests but not much of what is downloaded, and the server and Flutter change
together.

### What a refresh should cover

To discuss. A refresh covers every title with a TMDB id in the profile, so a 100-show library makes at
least 100 requests a day even at one request per show, plus its movies and recommendations. Many of
those titles rarely change, or change in ways the user is never shown. What should be refreshed daily,
what less often, and what not at all unless something asks for it?

| Title | What a refresh can change for the user | Worth asking |
| --- | --- | --- |
| Watching or caught up, still airing | New episodes and seasons, the reason to refresh | Daily? Or timed to the next air date, when TMDB gives one? |
| Watching or caught up, ended or canceled | Rarely anything; a revival | Weekly or monthly? |
| Archived as completed | New Releases lists it when something new airs | Daily, or weekly? Less for a show that has ended? |
| Archived early | No new-episode notice, by rule | Only when unarchived or opened? |
| On a suspended source | Its new-episode badge, and what turning the source on restores | Weekly, and when the source is turned on? |
| Movie not watched | Where it can be watched and its release dates, which place it on Watch Now | Daily? Less once it is on one of the user's sources? |
| Movie watched | Nothing it is listed by | Never? |
| Recommendation | Its card's details and where to watch | When its card shows, if the details are old? |

- **Titles refreshed less often need a date of their own**, where today's record is one per profile.
- **Acting on an old title may need a refresh first**: unarchiving, starting to watch or turning a source
  on all read what has aired.
- **Does Settings' Refresh still cover everything**, whatever the schedule says?
- **Watch providers change without an air date**, so a schedule built only on air dates would leave them
  stale.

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

## Open questions

- Which day counts: the server's local date is the obvious choice, but a client in another time zone
  would see "today" change at a different hour.
- Should the server run the daily refresh on its own schedule, so clients never trigger it and only
  read the result? That removes the client timeout problem entirely, but the server then refreshes
  profiles nobody has opened.
- While connected to a server, should Flutter keep refreshing on the device with its own key, or take
  the server's refreshed data through sync and refresh itself only when offline or without a server?
- Remove `SyncClient.refreshShowsMetadata`, or use it if Flutter is to lean on the server's refresh.
