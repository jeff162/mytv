# TMDB Usage

Make every client and the server call TMDB in a deliberate, bounded way, and never let a slow TMDB answer
look like the household server going offline. Titles are already fetched only when they are out of date, and
shared between profiles and devices
([TMDB data is stored, not looked up](../architecture.md#tmdb-data-is-stored-not-looked-up)); this is what
remains.

## Where TMDB is called today

Server (`server/services/tmdb.ts` is the only place that reaches `api.themoviedb.org`):

- `POST /api/shows/refresh` refreshes the profile's titles that are out of date, one at a time, each with one
  request for the details with providers appended. A show takes one more for each season needed for episode
  dates (`episodeDateSeasonTargets`, capped by how many profiles are on different seasons of it, plus the
  specials).
- `GET /api/tmdb/search`, `GET /api/tmdb/show/:id`, `GET /api/tmdb/show/:id/season/:season`,
  `POST /api/search` and `GET /api/search/:mediaType/:tmdbId` answer the web's Add Title and Update
  Progress dialogs live.
- `POST /api/recommendations/:id/details` fills a recommendation's details the first time its card
  shows.
- `/api/image-proxy` fetches posters from `image.tmdb.org` once and caches them on disk.

Web client:

- Asks for the refresh about 1.5 s after Watch Now loads, on a pull to refresh, and whenever Settings'
  Refresh is pressed.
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
  a server. Its refresh (`title_refresh.dart`) follows the server's rules with the same requests per title.
  `RecommendationDetailsFiller` fills missing card details, and the web's cards do the same; both skip
  a fill already running and wait 5 minutes after a failed one.

## Problems

- **A slow request looks like the server going offline (web).** `fetchWithAuth` aborts a request at its time
  limit, 5 s for most, and treats the abort as the server being unreachable, so the web switches to offline
  mode and queues what it was sending. A refresh has a longer limit and is never queued, but one that passes
  it still does this.
- **No limits or backoff.** The server does not slow down when TMDB answers 429 (too many requests).
  Flutter stops a refresh on a 429 and waits before the next try, but does not read `Retry-After`. Neither
  sets a timeout on its TMDB requests.

## Direction

### Web: a timeout must not look like the server going offline

On a timeout, ping the server (`checkServerPing`) before switching to offline mode; a request that fails
outright still switches straight away. Do this with
[the slow server check](misc.md#one-slow-server-check-shows-the-web-app-as-offline), which needs the same
rule. An edit that timed out may already be saved on the server, so decide how it is sent again.

### Other changes

- **Timeouts on TMDB requests, and waiting for `Retry-After` on a 429**, on the server and in Flutter.
- **Web Update Progress reads the stored seasons** instead of asking TMDB each time it opens.
- **One request per show**, below.

### One request per show

A show takes up to six requests because its details list each season's episode count but not the
episodes' dates, which the app needs to tell what has aired. Those come from one more request per season
(`episodeDateSeasonTargets` on the server, `_episodeDateSeasonTargets` in Flutter, each at most four for one
viewer, plus the specials). A season that does not exist, such as the one after the latest, costs a request too.

TMDB's `append_to_response` can carry seasons in the details request, beside the providers already
there: `/tv/123?append_to_response=watch/providers,season/4,season/5`, up to 20 sections.

- **A show in the library** takes one request. Choose its seasons from the stored details and the user's
  position (on the server, every profile's that has the show), plus the season after the last one known, in case it was announced since.
- **Check the answer with the existing season rule**, and make one more request, with the missing seasons
  appended, when it wants any not asked for.
- **A show being added** takes at most two, because there are no stored seasons to choose from.
- **The limit on seasons can go.** It can drop the upcoming season, which is added last.
- **Keep only the episode fields stored today** from the appended seasons, whose cast and crew are large.

Before building it, confirm with a real call that a season that does not exist is left out of the answer
rather than failing the whole request, and that the limit is still 20. Neither has been tested. This
lowers the number of requests but not much of what is downloaded, and the server and Flutter change
together.

### What a refresh should cover

To discuss. Every title is treated alike today, so a refresh covers every one with a TMDB id in the profile, so a 100-show library makes at least 100 requests a day even at one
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
