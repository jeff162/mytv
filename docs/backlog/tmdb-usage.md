# TMDB Usage

Make every client and the server call TMDB in a deliberate, bounded way: fetch a title only when its stored
details are out of date, share the answer instead of repeating the request, and never let a slow TMDB answer
look like the household server going offline.

[shared-titles.md](shared-titles.md) comes first, because refreshing by age rests on its `titles` table and
`fetchedAt`. The [web offline fix](#web-a-refresh-must-not-look-like-the-server-going-offline) depends on
nothing here and can be done at any time. It is the part users see: on the first web load of the day the web
app reports the server offline and then back online a few seconds later.

## Where TMDB is called today

Server (`server/services/tmdb.ts` is the only place that reaches `api.themoviedb.org`):

- `POST /api/shows/refresh` refreshes every show and movie with a TMDB id in the profile, and its
  recommendations. Shows are done one at a time, each with one request for the details with providers
  appended, then one for each season needed for episode dates (`episodeDateSeasonTargets`, at most
  four, plus the specials). A movie is one request, with its release dates and providers appended. It refreshes on every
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
- **The same show is fetched once per profile**, and again by each device.
- **A failed server refresh reports success.** `fetchTmdb` answers null on any failure, so with TMDB down or
  refusing requests every title is skipped and the route still answers `success: true`. The browser records
  the day as refreshed and Settings says the air dates were updated.
- **A partly failed refresh loses episode dates (Flutter).** When a season request fails
  (`_withEpisodeDates` ignores any season error, a rate limit included), the show is stored without that
  season's episodes, replacing the copy that had them. Aired episodes are then counted from the season's
  `episode_count`, so unaired ones can show as available until a later refresh works. The server keeps the
  stored episodes, but does not report that a season failed.
- **A device's refresh is lost at its next sync**, which puts the server's older details back (see
  [shared-titles.md](shared-titles.md#why)).
- **No limits or backoff.** The server does not slow down when TMDB answers 429 (too many requests).
  Flutter stops a refresh on a 429 and waits before the next try, but does not read `Retry-After`. Neither
  sets a timeout on its TMDB requests.

## Direction

### Web: a refresh must not look like the server going offline

- **A refresh is not a queued change.** Send it with `onlineOnly: true` and `SLOW_REQUEST_TIMEOUT_MS`
  (`src/lib/api.ts`); a refresh missed offline is covered by the next one.
- **A timeout alone does not mean offline.** On a timeout, ping the server (`checkServerPing`) before
  switching to offline mode; a request that fails outright still switches straight away. Do this with
  [the slow server check](misc.md#one-slow-server-check-shows-the-web-app-as-offline), which needs the same
  rule. An edit that timed out may already be saved on the server, so decide how it is sent again.

### Refresh by age

- **Each title has its own age**, `titles.fetchedAt`, in place of today's daily record per profile
  (`dailyRefresh.ts`, the `tmdb-refresh` tasks). A refresh covers the profile's titles that are out of date,
  so one that stops partway carries on from there next time.
- **Flutter syncs first, then fetches what is still out of date**, with its own key, so it uses what the
  server or another device already fetched. When the server can't be reached it goes straight to fetching.
  Each title fetched is stored at once and sent to the server, at the next sync if it is offline now.
- **The web asks the server**, which applies the same rule with its own key. Requests that arrive during a
  refresh wait for it, and a title is fetched once however many profiles have it.
- **A refresh stops and says so when TMDB is failing**, as Flutter's does now, and skips only a title TMDB
  does not know.
- **Two devices opened at once may both fetch a title.** That is harmless and not worth preventing.
- **No refresh on the server's own schedule**, because it would fetch for profiles nobody opens.
- Remove `SyncClient.refreshShowsMetadata`, which nothing uses.

Proposed, for the user to confirm before building:

- **Out of date means 20 hours old.** With 24, opening the app a little earlier than the day before would
  skip that day's refresh.
- **Settings' Refresh fetches everything except titles fetched in the last 5 minutes**, so repeated taps
  cost nothing.

### Other changes

- **Timeouts on TMDB requests, and waiting for `Retry-After` on a 429**, on the server and in Flutter.
- **Web Update Progress reads the stored seasons** instead of asking TMDB each time it opens.
- **One request per show**, below.

### One request per show

A show takes up to six requests because its details list each season's episode count but not the
episodes' dates, which the app needs to tell what has aired. Those come from one more request per season
(`episodeDateSeasonTargets` on the server, `_episodeDateSeasonTargets` in Flutter, each at most four, plus the
specials). A season that does not exist, such as the one after the latest, costs a request too.

TMDB's `append_to_response` can carry seasons in the details request, beside the providers already
there: `/tv/123?append_to_response=watch/providers,season/4,season/5`, up to 20 sections.

- **A show in the library** takes one request. Choose its seasons from the stored details and the user's
  position (on the server, every profile's that has the show), plus the season after the last one known, in case it was announced since.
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

To discuss, and not needed for the first version, which treats every title alike. A refresh covers every
title with a TMDB id in the profile, so a 100-show library makes at least 100 requests a day even at one
request per show, plus its movies and recommendations, though a title shared between profiles and devices is
fetched once. Many of those titles rarely change, or change in ways the user is never shown. What should be
refreshed daily, what less often, and what not at all unless something asks for it?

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
