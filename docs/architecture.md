# Architecture

This document holds MyTV's detailed rules and the reasons for them. For an orientation, see
[PROJECT_OVERVIEW.md](PROJECT_OVERVIEW.md); for sync, see [sync.md](sync.md);
for running and packaging the server, see [hosting.md](hosting.md); for UI interaction patterns, see
[ui-patterns.md](ui-patterns.md).

## High-level shape

MyTV is a server and the clients that use it:

- **Server** (`server.ts`, which loads `server/main.ts`): Express, serving the API and both web apps. A checkout runs it through tsx; the packages run a built version.
- **Web app** (`src/`): React and Vite. It works through the server's API and keeps no copy of the library.
- **Flutter app** (`clients/flutter/`): keeps its own SQLite database, works without a server, and syncs with one when it is connected.
- **Desktop app** (`electron/main.ts`): Electron, packaging the server and both web apps for Windows, Mac and Linux desktops.
- **Database**: always SQLite, `mytv.db` on the server and a local database on each Flutter device.

**The Flutter app is local-first.** Each device's database is a real copy, so the app is fully usable with no server and no network. A server is optional to it: when there is one, it coordinates sync between devices, exports backups of every profile, lists the household's profiles and serves the web apps. The web app is the opposite, with the server's database as its only copy; what it can do offline is under [Progressive Web App (PWA) & Offline Availability](#progressive-web-app-pwa--offline-availability).

Flutter is the installed client: phones install its web build from the server (see [Flutter web build](#flutter-web-build)), or open it in a browser. The same code compiles as a native app, which is used in development; no native build is released, so what the docs say of native builds applies only there. Desktops use the React web app in a browser.

## Trust Model

There is no login. Anyone reachable on the network picks from SQLite-backed profiles; the household network is the trust boundary. This is the right setup for household self-hosting; pair it with Tailscale or similar for remote access without exposing the LAN. It is not suitable for untrusted or internet-facing hosting, which would need logins the server verifies. Any device on the network can join and sync a profile, with no enrollment step. A join password or an approval step would keep nothing out, because the web app and the rest of the API are open to the same network.

The boundary holds only if a browser inside the network can't be turned against it. A web page someone in the household opens can point a domain name of its own at the server's address (DNS rebinding), and the browser then treats the page and the server as one site. So the server answers only requests made to one of its own names (`refuseOtherHost` in [server/hostCheck.ts](../server/hostCheck.ts)), on every port that serves the API or a web app: any IP address, `localhost`, `MDNS_NAME` and the machine's own name under both `.local` and `.home.arpa` (both reserved for home networks, so no outside page can own a name there), the HTTPS names, and anything listed in `ALLOWED_HOSTS`. API routers match paths case-sensitively (`server/apiRouter.ts`), so the checks that run before the routes, such as the protocol check, see the same path the routes match.

The server refuses to start if `AUTHORIZATION_REQUIRED=true` or `MYTV_DEVICE_JOIN_PASSWORD` is set, because an operator who set one expects protection the server does not have.

## Major Subsystems

### Authentication & Identity Model

A request names only its profile, by its id in the `x-profile-id` header. There are no accounts: everything on a server belongs to its one household. Resources (shows, recommendations, sources) are mapped to the profile id, and the household source list to its sentinel id (see _Source scoping_ below).

Every route that acts as a profile refuses a request that names none (400) or names one the server has no row for (404, with `profileNotFound` and `takenLocal`, as in the sync refusal described in [sync.md](sync.md)), before it reads or writes anything. Without the check a request for a deleted profile, or a client that lost its profile, wrote rows under an id no profile list shows. Household send routes also accept a registered private profile (_Household sends for private profiles_); `POST /api/sync/profiles` accepts the profile it adds; and the routes about no one profile (the profile list, a profile named in the path, TMDB lookups) take no profile. Each route declares which by how it is added (`server/auth.ts`), and `server/tests/profileCheck.test.ts` fails on a route that is neither checked nor listed as taking no profile. The restore-generation check on replayed web requests (`refuseReplayAfterRestore`) leaves a request for a missing profile to that check, so the page learns the profile is gone rather than that it was restored. The web app leaves a profile the server answers is gone for the profile chooser, saying why (`PROFILE_GONE_EVENT` in `src/lib/api.ts`, handled in `AuthContext`).

### Database Schema

Core entities:

- **Profiles**: Represents an end user. Includes `name`, and its picture as `initials` and `color`, which each client draws itself (`src/lib/profileAvatar.ts` and Flutter's `profile_avatar.dart`, held together by `test/fixtures/profile-avatar.json`). Null `initials` means the name's own, so a rename updates them.
- **Titles**: What TMDB says about a show or movie, one row per media type and TMDB id, shared by every profile that has it, on the server and on each Flutter device: its name, poster, air dates, season and episode totals, and stored details (`tmdbData`). See _TMDB data is stored, not looked up_ below.
- **Shows**: The primary object, one row per profile and title. Contains the TMDB id, user watch state (`currentSeason`, `currentEpisode`, `status`), rating, and comments. The title's stored details carry the show's current watch providers for `TMDB_WATCH_REGION` and its original networks. A show's `service` is the user's choice: when a show is added, both clients suggest it by matching those providers and networks against the profile's sources (`suggestServices` in `src/lib/sourceGraph.ts`, Flutter's `SourceHelper`). It is filled in only when exactly one source matches. With several, the user chooses; with none, TMDB's top provider is shown as a hint and not filled in, because it may be a service the user does not have. A TMDB refresh never changes a show's service.
- **Sources**: Represents the streaming services (e.g., Netflix, Hulu) the user has access to. Sources can point at one another in two ways: `aliasForSourceId` for true synonyms like `HBO Max` and `Max`, and `providedBySourceId` for channels that ride on top of a base provider like DirecTV, Fubo, or YouTube TV. Availability flows through that chain, so suspending a base provider also suspends the channels mapped to it, while deleting the base provider clears the relationship and leaves the child source standing on its own again. Sources can be scoped per-profile or shared across the household — see _Source scoping (per-profile vs household)_ below.
- **Recommendations**: Hand-curated or received recommendations for new shows, storing title, notes and the TMDB id. Its poster and stored details (`tmdbData`) are its title's, like a show's; its card shows them as year, seasons, rating and where the profile can watch it. A recommendation's `service` is where the recommender watches it, which says nothing about where this profile can, so neither the card nor Accept reads it as the profile's service; see _Where a recommendation can be watched_ below.
- **Recommenders**: Who recommended a show or a recommendation, one row per parent and person, linked to a friend when the person is one. See _Recommenders_ below.
- **Contacts**: Stores links to other user profiles to enable sharing or recommending. Profile-scoped: each profile keeps its own friends list, each friend a name and, when they use MyTV, their profile id. No profile is its own friend: the contact routes refuse that link, and sync and restores keep such a friend by name alone (`server/friendLink.ts`). Bob's friends aren't visible from Alice's profile, even on the same server.
- **Instance**: A server-wide singleton row carrying a per-database GUID. Populated lazily by `server/instance.ts:getInstanceId()` on first read. Embedded in every backup payload so the import flow can warn when a backup looks like it came from a different MyTV install — see _Cross-system backup warnings_ below.

### Titles: TV and movies

A show or recommendation is TV or a movie (`mediaType`, `tv` or `movie`), and so is each title in the
received and sent records and in a share code or household send. TMDB numbers movies and TV separately,
so TV 1234 and movie 1234 are unrelated: a TMDB id names a title only together with its media type.
`src/lib/titleIdentity.ts` and Flutter's `title_identity.dart` hold the rules, and
`test/fixtures/sent-summary.json` holds both to them.

- **What is the same title.** Every match compares the media type first: a TMDB match is the same media
  type and TMDB id (`isSameTmdbTitle`), and a match that also allows the title is the same media type and
  either the TMDB id or the title ignoring case and surrounding spaces (`isSameTitle`). A series and a film of one name are two
  titles. This covers search's library check, a recommendation's Already in Library badge, share-code and
  household imports, household send marks, the sent record and backup merges.
- **A profile holds a TMDB title once**, among its shows and again among its recommendations. Add Title,
  Accept and Find on TMDB check for it, but only against the copy of the profile that client holds, so two
  devices can each add one. The server takes the second copy and combines the two at once, whichever path
  brought it (`server/services/titleCopies.ts`), and at startup for copies already stored
  (`duplicateRepair.ts`).
  - The show furthest along is kept whole, since its progress, status and episode marks belong together.
    It gains the notes and recommenders of the others, and a rating, service or "suggest to others" it
    lacks. The oldest recommendation is kept, with
    the notes and recommenders of all.
  - Combining is not refusing: a refused copy would leave its device to move its own progress, notes and
    marks to a row it may not have yet.
  - Both rows as they were just before, with their episode marks and recommenders, are kept in
    `combined_copies`, because the sync log is purged and the progress of the copy removed would leave no
    trace. It is for explaining or putting right a combine by hand: no screen reads it, and it is neither
    synced nor in backups. It goes with the profile or Delete All My Data.
  - The user isn't told, because the one show left is plain to see and easy to put right.
  - Titles entered by hand without a TMDB id are left alone, since two titles can share a name.
- **Missing reads as TV.** A row, sync payload, share code, household send or backup without a media type
  is TV, because one made before MyTV handled movies has none. A value that is not a media type is refused
  rather than guessed: the database checks the column, sync skips the operation, and a share code or
  backup holding one is refused whole with a message.
- **Fixed at creation.** Nothing edits a title's media type, so updates never carry it; Accept copies the
  recommendation's to the show.
- **Search finds both kinds.** Add Title and Add Recommendation search with TMDB's `/search/multi`, which
  ranks TV and movies in one list (two searches could not) and also returns people, who are dropped.
  Each result carries a TV or Movie badge and its year, so a series and its film can be told apart. A
  picked result is opened by its media type and TMDB id, never by searching its name again, which could
  open the other title of that name (the web's `GET /api/search/:mediaType/:tmdbId`). Enter takes
  TMDB's first result of either kind, and the confirm step's badge shows which it found.
- **A title typed in by hand says which it is.** Manual entry, and a recommendation saved without a
  picked suggestion, offer a TV / Movie choice starting at TV, because nothing else can tell and a
  silent default would misfile movies.
- **A title typed in by hand can be found later**, with Find on TMDB ([below](#find-on-tmdb)).
- **Movie details** come from `/movie/:id` with `release_dates` and `watch/providers` appended, one
  request. A movie stores the watch region's release dates and providers only, the providers under the
  `watch_region` and `watch_providers` keys TV details use, and no `service`, because its availability
  is worked out from all its providers rather than one picked service. `movieDetailsAsStored` in
  `server/services/tmdb.ts` and Flutter's `TmdbService` shape them, held together by
  `test/fixtures/tmdb-movie-details.json` (search results by `tmdb-search.json`). Both refreshes,
  Accept's fresh details and a recommendation card's details ask by media type.
- **A movie has no position.** Add Title offers it no service, season, episode or Caught Up, and its
  `currentSeason` and `currentEpisode` keep their defaults, which nothing reads for a movie.
- **Where a movie lives.** A movie is one item, so it has one home at each stage. Not yet watched, it is
  on Watch Now's Movies tab (the open tab is remembered per browser or device) and under Library's Want to
  Watch. Library Watching and Suspended hold shows only. Watched opens the archive dialog, which records it
  `completed` (a movie has no episodes, so `isFullyWatched` is true for one), and it is listed in the
  Library Archive with the shows; Unarchive returns it to both. Shows' Available, Caught Up
  and New Releases leave movies out.
- **A watched movie records where it was watched.** The archive dialog's Watched on field saves it as
  the movie's `service`, and the Archive card shows it, because once watched the place is a fact about
  the movie rather than a question of availability. The field starts from the one source the movie is
  included on (subscription, free or with ads) and on, when there is exactly one, and otherwise starts
  empty with the profile's sources it is on listed first (`watchedOnSuggestions`, held by the
  `watchedOn` cases of `test/fixtures/movie-availability.json`). It is also offered in the Notes dialog
  of a watched movie, starting from what was saved, but not before the movie is watched, when its
  availability is worked out instead (below), and nothing reads its `service`: an unarchived movie keeps
  the one it was watched on, so Library neither sorts it by that service nor calls it paused. Saving it
  adds no source.
- **A movie's availability is worked out, not stored.** `src/lib/movieAvailability.ts` and Flutter's
  `movie_availability.dart` read all of TMDB's providers each time (JustWatch data, the watch region's
  only), because a movie's value is answering "can I watch this now" as providers change, and
  `test/fixtures/movie-availability.json` holds both to the same results. Providers match sources as a
  show's service suggestions do (by name, or an OTA source by network). The Movies view's sections:
  - **Available**: an included, free or ad-supported provider is one of the profile's sources that is
    on. Most recently added first.
  - **Elsewhere**: released but not on a source that is on. The card's line gives the easiest way to
    watch, in order: a source of yours that is paused, free (or with ads) on any service, rent, a
    subscription service you do not have, buy, or not streaming. Free comes first because adding a free
    service costs nothing, and rent comes before a subscription because renting one movie is more likely
    than signing up for a service. Rent and buy name a store that is one of your sources first, else
    TMDB's first: a store becomes one by making it an alias of the service it belongs to ("Apple TV
    Store" as Same as "Apple TV"), and since stores only ever appear under rent and buy, that alias
    never makes a movie Available. Most recently added first.
  - **Coming**: not released. Any provider at all means released. Without one, the digital release date
    (TMDB release type 4) decides, because a movie only in cinemas cannot be watched from a source; with
    no digital date, a movie is coming while its theatrical release is ahead or within
    `COMING_AFTER_THEATRICAL_DAYS`, since it is still in cinemas, and otherwise not streaming. Soonest
    date first, undated last.

  The provider list offers **Add as source** on a service to watch on (subscription, free or with
  ads) that is not a source, which adds it as a streaming source that is on, so a movie found free on
  Pluto TV can move to Available in one tap. Stores to rent or buy from do not offer it, because they
  are not somewhere a show or movie is watched.

  TMDB's data cannot say what the user's plan covers (a paid channel on Prime, say), which the movie's
  notes are for, and it can lag reality by a few days.
- **The NEW strip on a movie** marks one that became available in the last week. Providers are
  refreshed, not logged, so each refresh records it in `shows.availableSince` (`availableSinceAfterRefresh`):
  the refresh time when the stored and new TMDB data, judged against the same current sources, go from
  not available to available; kept while it stays available; cleared when it is not. Turning a source
  on therefore marks nothing new: NEW means newly streaming. It is metadata the refresh owns, like
  `lastAiredDate`, so no edit or sync operation carries it; devices take the server's from the profile
  snapshot and work out their own when they refresh, and backups carry it.
- **JustWatch is credited wherever its data shows**, as TMDB's terms require: the movie provider list,
  the Movies view, Library while it lists an unwatched movie, the service picker's suggestions and the About text.

### Schema evolution

Two goals shape this subsystem:

1. **Schema changes don't require users to reinstall.** The database is the user's library — a schema change is a refactor, not a reset.
2. **Backups restore without losing or mangling data.** A backup is either read correctly or refused with a clear message, never imported half-understood.

The moving pieces in service of those goals:

- **`buildBaseSchema(db)`** in [database-migrations.ts](../database-migrations.ts) constructs the latest schema in an empty database. A fresh install and an upgraded install must end with the same schema, so a migration's change goes into `buildBaseSchema` too.
- **`applyMigrations(db, targetVersion?)`** is the ladder of forward-only evolutions. Each rung takes a database from v\_(N-1) to v_N. The optional `targetVersion` stops the ladder early, so a test can check one migration against a database built at the version before it.
- **`server/rowInserts.ts`** is the one place a show, source or recommendation row is inserted. It writes every column, with its own default for one the caller leaves out, because an upgraded database keeps the column defaults it was created with, and passes the title details a show or recommendation came with to the shared `titles` row; a column added to a row type in `server/db/types.ts` needs a default there.
- **`BASELINE_SCHEMA_VERSION`** is where the ladder starts: the schema `buildBaseSchema` had at MyTV's first public release. A database older than the baseline is refused at startup rather than reset, because it may be the only copy of a household's data. Flutter's local database has a baseline of its own (`LocalDatabase.baselineSchemaVersion`), except that a device database older than it starts again empty, because a phone has no operator to move the file aside. Backups from before that release are refused too (`OLDEST_RESTORABLE_BACKUP_FORMAT`).
- **`backupFormat`** on every export, set from `BACKUP_FORMAT_VERSION` in [server/backupFormat.ts](../server/backupFormat.ts), is the backup's own version, separate from the schema version.

At startup, [server/db.ts](../server/db.ts) detects whether the database is empty and picks one of two paths: fresh installs call `buildBaseSchema` and stamp `user_version = LATEST_SCHEMA_VERSION` directly; existing installs run `applyMigrations` to climb whatever ladder rungs they're missing. A database at a version newer than `LATEST_SCHEMA_VERSION`, left by a newer MyTV after a downgrade, is refused at startup, because this code would write tables it does not know.

**Backup format versions.** A backup is a JSON document that import reads field by field and merges into the live tables, not a copy of the database, so most schema changes leave it alone. The format version goes up only when an export changes in a way import can't read as-is: a field renamed or removed, a value whose meaning or units change, or data restructured. Adding an optional field doesn't bump it, because import treats missing fields as absent. On import, `upgradeBackupFormat` runs before anything else. The web app also learns the newest format from `/api/config` (`backupFormat`) and refuses a missing or newer one before asking how to import it; the server's check is the one that counts.

- A backup with no `backupFormat` predates format versioning and is refused as too old. So is one below the oldest supported format.
- A backup with a newer format than this copy of MyTV knows is refused, because older code could silently drop or misread what it doesn't understand.
- An older but supported backup is brought up to the current format by one upgrade step per bump (`BACKUP_FORMAT_UPGRADES`), each a plain function on the JSON. A step that meets data it can't convert stops the import before anything is written.

The format number means the same thing to every client, while each client's database has its own schema numbering (the server and Flutter count separately). `schemaVersion` is still written for diagnosis; import does not read it. The reminder to bump the format sits next to `LATEST_SCHEMA_VERSION`, so the question comes up whenever a migration is added.

**Migration-authoring convention**: each rung evolves a v\_(N-1) database to v_N and may assume that pre-state already exists. Migrations should not construct missing tables from scratch — that's `buildBaseSchema`'s job, and a migration that quietly creates what it expected to find hides a broken upgrade. Use `CREATE TABLE IF NOT EXISTS` only for _new_ tables a migration is itself introducing.

### API protocol

The server and its clients agree on one API protocol: the shapes of requests, responses and sync payloads. Its version lives in [shared/protocol.json](../shared/protocol.json), read by the server, the web app and Electron, and generated into Flutter's `ApiProtocol` by `npm run gen:shared-messages`.

- **Every request names it.** The web app, Flutter, Electron and the browser helper send `x-mytv-protocol` with the version on every API request.
- **The match is exact.** `refuseOtherProtocol` in [server/protocol.ts](../server/protocol.ts) refuses a request that names another version, or none, with a 409 that carries `protocolMismatch: true`, `update: "client"` or `"server"`, and the server's version in the same header. Nothing is done for a refused request, so the client keeps it queued.
- **A few paths answer any version.** `/api/config` (which reports `protocol`), the image proxy and the Caddy root certificate stay open, so a client can find out what it's talking to and an older one can still show its message.
- **The client says which side to update.** The web app shows "MyTV was updated · Tap to reload" or "The server needs updating" in its offline indicator. Flutter checks `protocol` in `/api/config` before anything else when it negotiates, sets `ServerConnectionService.protocolMismatch` on a refusal, and shows a sync banner: reload on the web build, update the app on a native one, or update the server.

Bump the version when a change can't be read as it is by the other side: a field renamed or removed, a value whose meaning or units change, or a new kind of sync row. A new optional field doesn't need one. Each side converts what it stores when the version goes up, so old shapes never travel: a server migration converts its rows and the sync log, a Flutter upgrade step converts the device's rows and queued changes, and a step in `QUEUED_REQUEST_UPGRADES` ([src/lib/offlineQueue.ts](../src/lib/offlineQueue.ts)) converts the web app's offline queue. Each queued request keeps the protocol it was written under and is sent as that version, so a request from before a bump whose step is missing is refused rather than read in the new shape; the replay then drops it and tells the user, so a bump that changes a request the web app can queue needs its step. Nothing adapts an old shape at runtime: accepting a range of versions would mean code on both sides that reads old shapes, kept for as long as an old copy might still be running.

### Source scoping (per-profile vs household)

Each source row's `profileId` column is either an actual profile id (the profile's own list) or the literal sentinel `'__household__'` (the household list, shared by every profile that uses it). The shape of every `WHERE profileId = ?` source query is unchanged — only the value differs. The household list is an internal profile: it has no row in `profiles` and appears on no screen. No profile may have that id: profile creation refuses it (`server/services/profileCreation.ts`), and so does a full-backup restore.

`server/sourceScope.ts` is the single place that resolves which value to use: `getSourceScopeId(profileId)` returns the sentinel when the profile uses the household list (`profiles.useHouseholdSources`), otherwise the request's `profileId`. Routes call this instead of reading `req.profileId` directly. A private profile, which has no row in `profiles`, can use the list too (_Private profiles on the household list_ below).

A new profile starts on the household list when some profile, private ones included, uses it, and on its own empty list otherwise. Joining and leaving are in `server/services/householdSources.ts`, run in one transaction whether they come from the web app (`PUT /api/profiles/:id/household-sources`) or from a Flutter device's queued profile change:

- _Join_: when no other profile uses the household list, it is replaced by a copy of the profile's own list (new ids, alias and provider links remapped) and its generation is raised. Otherwise the profile only switches to it: its own sources are not added, because the household list says what the household has, and joining should not change it for everyone using it. A source that is missing can be added to it.
- _Leave_: `householdLeave` is `restore`, which switches back to the profile's own list unchanged, or `copy`, which adds the household's sources to the own list: a source with the same name, ignoring case, takes the household's version, keeping its id and raising the version of each group that changes, and the others are copied in under new ids. Links follow each source to its place in the own list. The changes are logged under the profile as ordinary source changes, each after the sources it links to, because a device's own merge is checked change by change when pushed and an edit made out of order could form a loop the finished list does not have. The last profile to leave deletes the household list and raises its generation.
- The setting change itself is logged under the profile, so the profile's other devices switch lists when they pull it.
- A Flutter device that already made the merge on leaving sends those rows as ordinary changes, and its leave says so (`householdListsSent`), so the server does not do it again.
- `GET /api/profiles/:id/household-sources` gives the joined date and how the profile's own list compares with the household's, for the leave dialog, and whether another profile uses the household list.

The profile's own list is kept while it shares, so Restore brings it back. Nobody edits it meanwhile, so it can go stale; Copy is for a profile that has shared long enough not to want it.

On the household list, suspending a source suspends it for every profile using the list — that's the whole point of the shared list.

Switching lists never breaks a show, because a show names its service by source name (`shows.service`), not by id. The web app keeps no copy of either list, so the server answers each request from the profile's current list; a queued offline edit to a source in a list the profile has since left is refused, because the id is not in its current list.

The Flutter app keeps the household list once per server under `__household__` in its `sources` table, however many of its profiles use it, and each profile's own list under the profile's id. A change made to the household list is queued under `__household__` and goes there even if the profile leaves before it is sent. Switching lists is local: the device shows the other list it already holds, and drops its copy of the household list once none of its profiles use it (`HouseholdSourcesService`, `_dropUnusedHouseholdList` in `sync_orchestrator.dart`). It can join or leave offline when it holds the household list: a leave that adds the household's sources makes the merge on the device and queues the rows before the setting change. Otherwise the switch needs the server.

**Private profiles on the household list.** The list is shared by definition, so a profile kept off the server can use it without any of its own data leaving the device. What the server keeps is a row per profile and device in `private_household_users`, sent with the registration the device makes on every sync (`server/services/privateProfiles.ts`). It is per device because several devices can hold a private copy under one id, and a copy that doesn't use the list must not end it for one that does.

- These rows count as users of the list (`householdSourcesInUse`), so it lasts while a private profile uses it, and removing the registration of a lost device can be what deletes it.
- A private profile can only join a list in use. Starting one copies the joiner's own list, which for a private profile is not on the server. The server has the last word: it grants the use only while the list has a user and says in its answer whether it did, because a list that is gone would otherwise look like an empty one and the device would replace its copy with nothing.
- Registrations are sent for every private profile on each sync and before a household send, so a device holds a leave back until its queued household changes are sent (`_sendHeldHouseholdLeaves` in `sync_orchestrator.dart`). Sent earlier, the server would refuse those changes.
- Delete All My Data and Replace on such a profile leave the household list alone, apart from the sources a Replace adds to it: a profile kept on one device should not clear the list for everyone.

**When a private profile's household list is gone,** or the device switches to a different server, the user chooses whether to keep the household's sources, added to the profile's own list, or go back to that list as it was. The list can go because the profile was its last user and was deleted from the server or had its registration removed on the web, or because the server was restored. Until the user answers, the copy is moved to a list id of its own (`setHouseholdSourcesAside`, `AppProfile.householdSourcesAside`), its unsent changes already in its rows and their queue dropped, because another profile here may start using the new server's list and the two would mix. The profile goes on showing the copy meanwhile, which is deleted once every profile using it has answered. Profiles on the server need none of this, since the server records which list each uses.

### TMDB data is stored, not looked up

What MyTV gets from TMDB is stored, and refreshed once it is out of date, instead of being fetched each time a screen shows it. Screens read the stored copy, so they work offline and don't wait on TMDB. Only search asks TMDB live, because its answers can't be known ahead of time.

- **The server keeps each title once**, in `titles`, keyed by media type and TMDB id and shared by every profile's shows and recommendations. A refresh for one profile therefore brings every profile's copy up to date. Readers join it (`SHOW_SELECT` and `RECOMMENDATION_SELECT` in [server/titles.ts](../server/titles.ts)), so the API and backups carry a show with its details inside, as if they were its own. A row's own `title` is used when TMDB has given no name, as for a title entered by hand, which has no `titles` row.
- **What replaces stored details.** An answer from TMDB does (`storeFetchedDetails`), but keeps the stored episodes of any season it lacks, because episode dates are fetched for the seasons around one viewer's position and other profiles may be on others. Details that come inside a show or recommendation (one the web adds, a backup) do not say when they were fetched, so they fill in a title that has none, or the episodes of a season that has none, and otherwise the stored ones stay (`offerTitleDetails`). `fetchedAt` is when TMDB gave the stored details, and empty when that is not known.
- **A title goes with the last row that uses it**, by database triggers (`createTitleTriggers`), so deleting a show, a profile or a whole library needs no step of its own.
- **Flutter keeps the same table on each device**, with the same rules and triggers. `LocalDatabase` takes the details out of a show or recommendation as it is stored and puts them back as it is read, so the screens and backups see whole rows.
- **Titles sync on their own, apart from the operation log** (`server/services/titleSync.ts`, `clients/flutter/lib/src/sync/title_sync.dart`). The rows in operations and snapshots carry no details, only the title's name. In each sync the device reads which titles the profile has on the server and how old each copy is (`GET /api/sync/titles`), sends those it holds newer and takes those the server does (`POST /api/sync/titles`). So a sync transfers only what changed, and what one device fetched reaches the rest of the household. Titles that only a Local to device profile has are never sent, because they would reveal what it watches.
- **The newest copy wins, by `fetchedAt`** (`isNewerCopy` in [server/titleFreshness.ts](../server/titleFreshness.ts) and Flutter's `title_freshness.dart`, both held to `test/fixtures/title-freshness.json`). Details of unknown age only fill in a title that has none. Where a title streams depends on the watch region, which the server and each device set separately, so one with a TMDB key keeps copies for its own region and one without takes the newest from any.
- **What a device sends is checked**, because it changes the title for every profile: its id and shape, and that the profile has it. A fetch dated ahead of the server's clock is stored as fetched now, or no later one could replace it.
- **A show takes one request.** TMDB's details give a season only an episode count, so the seasons whose episode dates are needed are appended to the details request. They are picked from the stored details, plus the season after the last known one in case it was announced since, and the answer is checked with the same rule: seasons it calls for that were not asked for take one more request, as a show being added always does (`requestShowDetails` in `server/services/tmdb.ts`, `fetchShowBundle` in Flutter's `tmdb_service.dart`). TMDB refuses a whole request that appends too much, so longer lists are split (`MAX_APPENDED`).
- **Update Progress and Add Title read the stored seasons**, and ask TMDB only for the episodes of a season stored as just a count.
- A show's details are TMDB's `/tv/:id` or `/movie/:id` answer with the watch region's providers. The providers ride on the details request (`append_to_response`), so they cost no extra call; a recommendation's fetch leaves out a show's per-season episode dates, because a card does not show them.
- A recommendation with a TMDB id and no details yet (just added or imported) gets them the first time its card is shown: the web calls `POST /api/recommendations/:id/details`, and Flutter fetches them on the device (`RecommendationDetailsFiller`).
- **Refreshing goes by each title's age.** Opening the app fetches the profile's titles older than `MAX_TITLE_AGE_MS` (or the weekly limit below), for another watch region, or lacking the episode dates of a season one of its viewers is on. It is 20 hours rather than a day, so opening the app a little earlier than the day before does not skip a day. Settings' Refresh fetches all but those fetched within `JUST_FETCHED_MS`. The web asks the server (`POST /api/shows/refresh`, `server/services/titleRefresh.ts`) when Watch Now opens or the page is pulled. Flutter checks at startup, on resume, on a profile switch and on a pull (`title_refresh.dart`): it syncs first, so it uses what others have fetched, then fetches the rest with its own key and syncs again to share it. The server does not refresh on a schedule, because it would fetch for profiles nobody opens.
- **Titles that rarely change are refreshed weekly** (`isRefreshedWeekly`, `MAX_WEEKLY_TITLE_AGE_MS`): shows TMDB says have ended or been canceled, with no next episode listed, shows archived early, and watched movies. Going by the uses of the profile that opened the app is enough, with no comparing of profiles: the details are shared, so anyone still following a show keeps it fresh for one who stopped. A show taken out of the archive goes by its new place at the next opening.
- **One refresh runs at a time**, and looks at each title again just before fetching it, so a title is fetched once however many profiles or pages ask. Each title is stored as it is fetched, so a refresh that stops partway goes on from there. It skips a title TMDB does not know; a rate limit, a refused key, TMDB failing or no connection stops it, the user of Settings' Refresh is told, and opening the app waits before asking TMDB again, for longer if TMDB's `Retry-After` says so. A short rate limit is waited out instead, once for each title. Every TMDB request has a time limit.
- TMDB details are cache data, not user edits. Writing them leaves `updatedAt` alone and logs no sync operation, so a refresh never beats a user's edit.
- Accept prefers fresh details from TMDB, which include episode dates, and falls back to the stored ones when TMDB can't be reached or is slow to answer.

### Find on TMDB

A title entered by hand has no TMDB id, so it has no poster, details or episode list. Find on TMDB, on its
Library or Recs card and in a show's Update Progress, makes it the TMDB title the user picks
(`FindOnTmdbModal.tsx`, Flutter's `find_on_tmdb_dialog.dart`).

- **What changes.** The TMDB id, name, poster and details come from TMDB. Progress, status, rating, notes
  and recommenders stay. A show with no service is offered one, as in Add Title.
- **What has aired counts as seen**: the newest episode is recorded in `lastAcknowledgedEpisode`, or
  everything that aired before the match would show as new. `src/lib/titleMatch.ts` and Flutter's
  `title_match.dart` have the rule, held together by `test/fixtures/title-match.json`.
- **The media type is part of the match**, so only titles of the same type are listed.
- **A title the profile has already can't be picked**, so a copy the user can see is theirs to sort out.
  One added elsewhere that this client hasn't seen is combined with it (_Titles: TV and movies_ above). A recommendation is checked against the other recommendations only.
- **The position may not be one TMDB lists**, since numbers kept by hand may count the seasons another
  way. It is kept, and the dialog says to set it in Update Progress.
- **It is an ordinary edit**: it syncs, the newest edit wins, and its Undo takes back only what it changed.
- **A backup from before a match** still names the title without an id, so merging one pairs a row by its
  own id first and adds no second copy.

### Where a recommendation can be watched

A recommendation arrives with the recommender's service, which is where they watch it. What matters to
the person receiving it is where _they_ can watch it, so both the card and Accept work that out from
the title's providers and this profile's sources, as Add Title does
(`recommendationServices` in `src/lib/sourceGraph.ts` and Flutter's
`SourceHelper.recommendationServices`, held by `test/fixtures/recommendation-services.json`).

- **A show** is on the sources `suggestServices` matches. The recommender's service counts only when
  TMDB matched none and it is one of this profile's sources, which is how a title typed in by hand, with
  no TMDB data, can still name one.
- **A movie** has no service. Its card shows the availability line Watch Now's Movies view would
  (_Titles: TV and movies_ above).
- **The card** says which sources a show is on (a paused one is marked), or the movie's line, in place
  of the recommender's service. A show on none of them says where else it is: "Not on your sources ·
  streaming on" the first two services, "+N" for the rest; "rent or buy" when it can only be rented or
  bought; "Not streaming" when it has no providers (`elsewhereAvailability`, held by the `elsewhere`
  cases in the same fixture). No line means nothing is known yet. The list carries the JustWatch
  credit, since the line is its data.
- **Tapping a card** that has TMDB details opens them in the Where to watch view Watch Now's movies use
  (web `WhereToWatchModal`, Flutter `showWhereToWatchDialog`): year, seasons or running time and
  rating, the card's line, the overview, a show's networks, who recommended it with their notes in full,
  then every provider by kind with this profile's sources marked and Add as source on a service to
  watch on. Under the providers are Accept (unless the title is already in the library) and Delete,
  which asks again; the view stays open while Accept asks which source to watch on, and closes once
  either is done. It is read from the stored details, so opening it costs no TMDB request.
- **Accept** gives the show the one source it is on; asks "Where will you watch it?" when it is on
  several, and dismissing that accepts nothing; and leaves the service empty when it is on none, for the
  user to set later. The client sends its choice (`service` in `POST /api/recommendations/:id/accept`),
  because the pick is the user's. The server never copies the recommendation's service and never adds a
  source: a recommender's "Netflix" would otherwise add a service the user may not have.
- A refresh also takes TMDB's current title for a row with a TMDB id, since that title came from TMDB and is never typed, so a rename on TMDB reaches the library.

### TMDB key on devices

The Flutter app searches and refreshes from TMDB itself, even when the server is unreachable, so it needs a TMDB key on the device. A server can give devices its own `TMDB_API_KEY` (`GET /api/tmdb/client-key`), which each stores on the device (_What is stored where_ below).

This is opt-in. `PROVIDE_TMDB_KEY_TO_CLIENTS=true` in the server's settings allows it; with any other value, or none, the server refuses the request. `.env.example` keeps the variable commented so operators see the option without enabling it by accident. `/api/config` says whether the server provides a key (`canProvideTmdbKey`).

- When the app reaches a server that shares its key and the device has none, it copies the server's and says so (`_copyTmdbKeyIfMissing` in `lib/main.dart`). It looks each time it loads its data from the server, once there is a profile, because the web build is connected to its server from the start and has no connecting step.
- A key the user removed is not copied again (`SecureSettingsService.tmdbApiKeyWasRemoved`), until they set or fetch one or clear the device's data.
- A key already on the device is never overwritten automatically.
- Local Configuration has a button that fetches the server's key, for a user who cleared theirs or whose server's key changed. Replacing a key asks first.
- The device then uses its own copy, so a key changed or no longer shared on the server does not change the one on the device.

### Hosting and packages

How the server is run, packaged and reached. The details are in [hosting.md](hosting.md):

- **[Local App Hosting](hosting.md#local-app-hosting-household-instance)**: the server listens over plain HTTP, and Caddy on the same machine gives the Flutter build the HTTPS address phones install it from. Also there: `.local` names, how a device is given that address and trusts Caddy's certificate, and what happens when the certificate changes.
- **[Desktop App](hosting.md#desktop-app-electron)**: the Electron package, which is the server on Windows and Mac, with a control window, settings, a tray icon and travel mode. Each package carries Caddy and the Flutter build.
- **[Headless Linux server packages](hosting.md#headless-linux-server-packages)**: a `.deb` and a tarball for Linux machines and Raspberry Pis without a desktop.

### What is stored where

Every server keeps its state in one **data folder**: the folder holding the database (`DB_NAME`).
Beside the database go its pidfile and, when the server runs its own Caddy, Caddy's folder (`caddy/`:
its certificate authority, certificates, config and admin socket). Caddy's folder follows the database
wherever `DB_NAME` puts it, because devices trust its authority, so the two have to move and be backed
up together: a database restored without it leaves every device having to install a new certificate.
The poster cache (`CACHE_DIR`) is `cache/` in the folder the server starts in. The Linux server
packages start the server in their data folder and the desktop app sets `CACHE_DIR` to its own, so in
every packaged install the cache is in the data folder too. It can be deleted at any time, since
posters are fetched again.

| Install | Data folder | Settings |
| --- | --- | --- |
| Desktop app, Windows | `%APPDATA%\mytv` | `.env` in the data folder |
| Desktop app, portable (Windows zip, Linux AppImage) | `mytv-data` beside the AppImage, or beside the zip's `mytv-bin` folder | `.env` in the data folder; one beside the executable is read too, and the data folder's wins |
| Desktop app, Mac | `~/Library/Application Support/mytv` | `.env` in the data folder |
| Desktop app, Linux `.deb` | `~/.config/mytv` | `.env` in the data folder |
| Server `.deb` | `/var/lib/mytv` | `/etc/mytv/mytv.env` |
| Server tarball | `$XDG_DATA_HOME/mytv` (`~/.local/share/mytv`), or `MYTV_DATA_DIR` | `.env` in the data folder |
| Git checkout (`npm start`, PM2) | the folder it starts in, usually the checkout | `.env` in the folder it starts in, or `MYTV_ENV_FILE` |

The desktop app's folder is Electron's `userData`, named after `name` in `package.json` (`mytv`): Electron reads `productName` only at the top level, and MyTV sets it only in electron-builder's `build` section. Adding a top-level `productName` would rename the folder, and existing installs would start without their data.

- The desktop app also writes its log, `debug.log`, to its data folder. The Linux server packages log
  to the journal.
- A checkout runs no Caddy unless `MYTV_CADDY` names one, and keeps `cache/` in the folder it starts
  in even when `DB_NAME` puts the database elsewhere.

What each client keeps on its own device:

- **The web app (React)** keeps no copy of the library. Under the server's address in the browser's
  local storage it keeps the chosen profile, saved answers for reading offline and queued writes (see
  [Progressive Web App (PWA) & Offline Availability](#progressive-web-app-pwa--offline-availability)).
- **The Flutter app, native builds** keep a SQLite database in the platform's databases folder
  (`database_location_io.dart`), which holds the library, the sync queue and the app's settings; the
  TMDB key in the platform's secure storage (`secure_settings_service.dart`); and library posters in a
  disk cache (`posterCacheManager`).
- **The Flutter app, web build** keeps the same database in the browser's storage for its address (see
  [Flutter web build](#flutter-web-build)), which the browser may clear.

### Local-First Sync Model

Sync is between the Flutter app's copies of a profile, one on each device, and the server's. A device saves each change to its own database and queues it as an operation. A sync pulls what the device missed, pushes the queue, and then refreshes from the server's rows. The server settles conflicts by rule where it can (the newest edit wins field by field, watched progress and sources are versioned, and deletes leave tombstones), and what no rule can settle is held for the user to decide. The web app takes no part, because it keeps no copy of the library.

The rules are in [sync.md](sync.md), along with server discovery, which profiles a device holds, private and waiting profiles, who a profile belongs to, and how restores and wipes reach devices. [sync-scenarios.md](sync-scenarios.md) has the end-to-end cases.

### Web app state: LibraryContext and RecsContext

`src/lib/LibraryContext.tsx` is the single owner of the active profile's shows and sources state on the client. It sits as a peer of `AuthContext` (mounted in `App.tsx`) and exposes `useLibrary()` for any component that needs to read or mutate shows/sources.

**Why this exists:** Every page and dialog that shows the library reads its shows, its sources, and whether a show's source is suspended. The context fetches them once, works out the suspended flag in one place, and holds the refresh listener and the changes, so a change made on one page shows on the others and each consumer only renders shared state.

**What it provides:**

- `shows: AnnotatedShow[]` — `Show` rows with a derived `isSuspended` boolean computed from whether the show's `service` matches a source whose `isActive === 0`. Re-derived via `useMemo` whenever shows or sources change, so toggling a source instantly re-flags every affected show without any per-mutator work.
- `sources: Source[]`, `loading`, `error`, `refetch()`, `refresh()` (fetch every title from TMDB again + refetch), `refreshIfDue()` (the same for titles out of date).
- Optimistic mutators: `addShow`, `updateShow`, `updateProgress` (`updateShow` with its undo), `deleteShow`, `markWatched`, `restore`, `dismissNotification`, `addSource`, `updateSource`, `deleteSource`. Each applies locally first, then hits the API, and re-fetches from the server on failure. Show saves go out one at a time, and so do source saves, so overlapping changes reach the server in the order they were made. Each mutator, here and in `RecsContext`, starts from the latest list rather than the one on screen, and on failure undoes only its own change (removes what it added, puts back the fields it edited or the row it removed; `src/lib/listRollback.ts`), so it does not wind back another change made while it was in flight. Adds are optimistic: `addShow`, `addSource`, and `addRecommendation` and `addContact` in `RecsContext`. The client makes the id, so the row is listed at once, offline as well (the add is queued), and the refetch after an online add swaps in the server's row with the same id. Accepting a recommendation is an `addShow` whose request is `POST /api/recommendations/:id/accept` with that id, so the show is listed at once too, and Undo deletes it through `deleteShow`. Each optimistic change, and each rollback, also replaces the saved copy of that list (`saveOfflineCopy`), so a reload while offline still shows it until the queue is sent.
- A single subscription to `mytv-force-refresh-data`. After the offline write queue flushes via `api.processSyncQueue()`, the context refetches and every consumer re-renders against the reconciled server state.

**Recommendations and friends:** `RecsContext` does the same for recommendations, friends, recommenders and the household inbox, with its own subscription to `mytv-force-refresh-data`, since those tables are not the Library's. Shows and sources flow only through `LibraryContext`.

### Progressive Web App (PWA) & Offline Availability

- **No service worker**: The web app registers none, so it behaves the same over HTTP and HTTPS (`HTTPS_PORT`): browsers run a service worker only over HTTPS and on `localhost`, so with one the app would open without the server there and nowhere else. A computer that wants MyTV without the server installs the Flutter build. The `localStorage` copies and queue below work over both and are kept. Builds before 2026-12-07 registered a Workbox worker, which answers every page load from its saved bundle. Two things remove it: `src/main.tsx` unregisters it and deletes its caches, reloading a page it served; and the server answers `/sw.js`, where that worker checks for an update, with one that deletes its caches, removes itself and reloads its pages (`server/main.ts`). Without the second, a browser whose old worker still served the old page would never load the new one, and with no `/sw.js` at all its update check would fail and it would keep the old worker.
- **Local Image Proxy**: To avoid CORS issues and allow offline display, `/api/image-proxy` fetches TMDB images and stores them in the cache folder (`CACHE_DIR`). It fetches TMDB image addresses and nothing else, and stores only images within a size cap (`server/routes/imageProxy.ts`), because it needs no profile and anyone who can reach the server can call it: an open proxy would let them have the server fetch addresses only it can reach, such as services on its own machine, and read the replies.
- **Offline Sync & Request Queuing**:
  - **The Context & Problem**: Mobile devices frequently encounter "lie-fi" (where the device thinks it is online via `navigator.onLine`, but the actual server is unreachable or the connection is stalled). We want to ensure a snappy UX where the user can rapid-fire update their watch states, even if they are in a dead zone or a subway with intermittent connectivity.
  - **The Approach (Read)**: Read (`GET`) requests fall back to localStorage (the system caches prior responses) so the interface remains viewable. A read that times out does the same, and with nothing saved it fails rather than showing an empty list. The saved copies are kept per profile (`mytv_fallback_<profileId>:<path>`), because most lists differ by profile and a shared copy would show one profile's shows to another after switching offline.
  - **The Approach (Write)**: Write (`POST`, `PUT`, `DELETE`, `PATCH`) requests are queued in `localStorage` (`mytv_sync_queue`).
    - If `navigator.onLine` is explicitly false, we queue immediately.
    - If `navigator.onLine` is true but the server might be unreachable, a request gets a short timeout (`fetchWithAuth`'s `timeoutMs`). One that hits it is queued at once, and the server is checked (`checkServerPing`). A failed connection, or two slow checks in a row, marks it unreachable, so later interactions don't each wait out the same delay. If it answers, it was only busy: the page stays online and the queued request is sent again straight away.
    - While anything is queued, a new write is queued behind it rather than sent, so an older queued edit can never land after a newer one.
  - **Replay** (`processSyncQueue`, with the queue in `src/lib/offlineQueue.ts`) sends the queue in order whenever the server is found reachable again, by a ping or by any other request's answer. One tab replays at a time, through a claim in `localStorage`, since the Web Locks API exists only over HTTPS. Each request is removed only once the server has answered it, so a tab closed mid-replay loses nothing. A stored request that can't be read (or a queue that can't be read at all) is moved to `mytv_sync_queue_unreadable` as the queue is read, because every change to the queue writes back what was read and would lose it; the device-only and server profile lists Flutter stores are kept the same way (`_storeProfiles` in `session_bootstrap.dart`).
    - **Answers.** A success removes the request. No answer, or a response that isn't MyTV's JSON (a proxy's 502/503/504 page) leaves it queued and marks the server unreachable. A timeout leaves it queued and checks the server, and while the server answers, the replay goes on a little later; so does a 500 that MyTV marks `retry`, a database failure of its own such as a full disk (`isTransientDatabaseError` in `server/db.ts`, the rule the sync push uses). Every API failure is answered in JSON for this (`answerError` in `server/api.ts`). Any refusal from MyTV (a 400, a 409, any other 500) drops it, since it would only fail again and hold up the requests behind it, and the user is told how many changes were not saved and why: a stale progress or Want to Watch edit, an edit of something deleted since (every edit route answers 404 for a row that is gone), data restored or cleared on the server since, an API protocol bump with no conversion step, or another refusal. A protocol refusal that an update of either side would fix leaves the queue waiting instead.
    - **Sent twice is harmless.** A request that timed out but was applied is queued and sent again, and two tabs claiming in the same instant can both send one. So a repeated create (its id is made by the page), including accepting a recommendation, is answered as before and changes nothing; a delete of a missing row succeeds; a repeated edit carries the same edit time; and a stale refusal of a progress edit the show already holds counts as sent.
    - **Edit time.** Each request carries the time it was made (`EDITED_AT_HEADER`, `src/lib/replayHeaders.ts`), and the show, friend and profile edit routes give each field to its newest edit (_Newest edit wins field by field_ in [sync.md](sync.md)). A live request carries none and applies whole.
    - **Restores.** The server sends the profile's and the household source list's sync generations on every answer for a profile, the page keeps the latest, and each queued request carries the ones it was made under. The server refuses a replayed request whose scope was restored or wiped since (`refuseReplayAfterRestore` in `server/services/syncGenerations.ts`), so a change made to data the user never saw is not applied to the restored rows. Flutter asks the user instead (scenario 15); the web keeps no copy of its own that could be kept apart, so it reports the change as not saved.
  - **Online-only requests**: Some requests mean nothing unless the server answers now: household sends, making and importing share codes, searches, backup import and export, Delete All My Data, and switching household sources. `fetchWithAuth`'s `onlineOnly` option makes them throw `ServerUnreachableError` instead of being queued or answered from the saved copy, because a replay would act after the user was told the outcome (a queued restore or delete would run later, unseen) and a saved answer would be stale or for another request. One that times out while the server still answers throws `ServerSlowError`, which says it may still go through. Slow ones (backups, restores, anything that waits on TMDB) get a longer timeout. The screens check the server when such a step opens (see [ui-patterns](ui-patterns.md#steps-that-need-the-server)).
  - **Gateway errors count as unreachable**: A 502, 503 or 504 whose body is not the server's JSON error comes from a reverse proxy (Caddy answering while MyTV is down), so it is handled like a failed connection.
  - **Background Recovery**: Once in the "server unreachable" state, a lightweight `HEAD` ping with a short timeout runs periodically to check if the server is back. When it succeeds, the queue replays.
  - **Graceful UI Updates**: When a replay has sent anything, the page dispatches a custom `mytv-force-refresh-data` event rather than performing a hard `window.location.reload()`. A hard reload interrupts UX (especially if the user is in the middle of typing a recommendation or scrolling). Instead, `LibraryContext` and `RecsContext` listen for this event and fetch their lists again, past any cache (`?t=` and the time).

### Flutter web build

The Flutter client also builds for the browser (`npm run build:flutter-web`, output in
`clients/flutter/build/web`). It is the installed client on phones, because a native app can be put on an iPhone only through
Apple's paid developer program or by re-signing it from a Mac every week, and on Android only by
sideloading. Remaining work is in [backlog/flutter-web.md](backlog/flutter-web.md). It runs the same code as the native builds, with the
platform pieces swapped at compile time (`*_io.dart` / `*_web.dart` pairs behind a conditional export):

- **Database.** SQLite compiled to WebAssembly (`sqflite_common_ffi_web`, `database_location_web.dart`),
  stored in the browser's storage for the page's address. Its engine files are not committed:
  `npm run setup:flutter-web` fetches the ones matching the package version into `web/`.
- **Served by the server.** When the server finds a build (`MYTV_FLUTTER_WEB_DIR`, the packaged
  Electron app's `flutter-web` resources, or a local `clients/flutter/build/web`), it serves it on a
  second port, `FLUTTER_WEB_PORT`, with the same API (`server/flutterWeb.ts`). The build needs an
  address of its own: it registers its own service worker, which would control every page of a shared
  address, the React app's included, and both apps need the address's root for their start page,
  manifest and service worker, where the server answers old React installs with a worker that removes
  itself. The port is bound to localhost: plain HTTP is no use to a phone, and a phone that opened
  it would make an install that cannot open offline. Caddy on the same machine gives phones the HTTPS
  address. Every release package carries the build, so a household never needs Flutter.
  Running from a checkout needs a local build, or a tarball of one packed elsewhere
  (`npm run pack:flutter-web`, `scripts/packFlutterWeb.js`).
- **Storage that may be cleared.** A browser may clear a site's storage, the database included, when
  the device runs low on space, unless it has granted the site persistent storage. The app asks for it
  at launch (`requestPersistentStorage` in `browser_web.dart`). Whether it is granted is the browser's
  call, and the user has no setting for it. A profile that syncs has the server's copy, so Settings
  shows a note only when the request was refused and the active profile has no server copy (made on
  this device, kept after a reset, or no server); the note opens `StorageRiskPage`, which explains it
  and says how to sync. Removing the Home Screen app also deletes its storage, and nothing prevents
  that.
- **Server address.** The build must be served from the same address as the server's `/api`, because the
  server sends no cross-origin headers. That address is therefore the server, and the build saves the
  page's own address as its configured server on first start (`ConfigPrecedenceService`), so it counts
  as connected for features that check for a configured server.
- **Canvas drawing.** Flutter draws to a canvas rather than using the browser's controls, so scrolling
  and text input feel less native than Safari's.
- **Its own font.** The web build draws with Roboto carried in the app's assets (`webFontFamily` in
  `mytv_theme.dart`) rather than the platform's font, which a page does not have, and the fallbacks
  the engine downloads from Google, which an install opening without internet would not get.
- **No discovery.** Browsers cannot send multicast DNS, so `ServerDiscoveryService.supported` is false
  and the discovery controls are hidden.
- **Sharing and files.** Text goes to the browser's share sheet where there is one, and is copied
  otherwise. A backup export opens the share sheet or, without one, downloads.
- **Offline start.** `web/sw.js` caches every file the app loads, fetching from the network first so a
  reachable server always delivers the current build. Flutter's own service worker is deprecated and
  only unregisters itself, so `web/flutter_bootstrap.js` does not request it. A service worker runs
  only on a secure page, so the build opens offline only when served over HTTPS
  ([HTTPS through Caddy](hosting.md#local-app-hosting-household-instance)).
- **New builds.** Each web build gets its own id (`MYTV_WEB_BUILD_ID`), compiled in and written to
  `build.json` beside it by `scripts/flutter-stamped.js`. The build stamp can't do this job, because
  rebuilding uncommitted work gives the same stamp every time. At launch and on each resume the app
  reads `build.json` (never cached), and when the id differs it offers a reload in the top banner and
  in About (`WebBuildUpdate`). It only offers and never reloads by itself, because a reload loses
  what is on screen, and after a bad deploy an automatic one would repeat on every launch. Reload
  first downloads every file the app loaded again, bypassing the browser cache, and only then reloads.
  Without that step a browser cache still holding the old `main.dart.js` would bring the old build
  back. The database is not touched.
- **One install per address.** A service worker and its storage belong to one address, so each name or
  port the build is opened from is a separate install with its own database. iOS also keeps a Home
  Screen app's storage apart from Safari's: adding the page to the Home Screen starts a new device,
  even after using it in Safari.

### Show status

A show's `status` is what its user has decided about it; whether they are caught up is worked out from the
position and what has aired. The rules are `src/lib/showStatus.ts` and Flutter's `show_status.dart`, held
together by `test/fixtures/show-status.json`. Want to Watch is stored because it cannot be worked out:
"added but never watched" does not describe a show put aside partway. Caught up is not stored, because a
stored copy goes stale the day an episode airs; the one exception is below. The server refuses any other value from every entry point (the routes, sync push and backup restore), because a show whose status
is none of these is on neither Watch Now nor Library. A show added without one is watching.

- **`want-to-watch`:** interested, not following it now, perhaps partway. Where a title starts when added
  or accepted, where Watch Later and Unarchive put a show, and where an unwatched movie stays. It is never
  new, so it is in neither section of Watch Now, and it stays in Library's Want to Watch on a paused source.
- **`watching`:** following it, with or without an episode to watch. Adding with a position, Start Watching
  and any new position set it.
- **`caught-up`:** watching a show with nothing known to have aired (no TMDB data), whose user says there
  is nothing to watch. This is the one case that cannot be worked out. Once TMDB data says what has aired,
  it reads as watching.
- **`completed` and `archived`:** archived, finished or early.

**Watched wins over Watch Later** when two devices make them without seeing each other
(`server/showProgress.ts`). An episode watched is something that happened, and Watch Later is easily chosen
again. Watch Later carries the progress version its device last saw and is refused once the progress has
moved on, and its user is told. A progress edit takes a Want to Watch show to watching, whichever clock is
later, unless it says Want to Watch itself (an undo, a restored backup). Neither loses the position.

### Watch Now and Library

Watch Now lists the shows being watched, whether or not an episode is out, and Library holds every title,
so "what am I watching?" and "where is that show?" each have one answer. The statuses are under
[Show status](#show-status); this is how the two pages list them, in both clients.

- **Watch Now has one row of tabs, Available | Caught Up | Movies**, because a second row would be one too
  many on a phone. Available is the watching shows with an aired episode left, however many have aired: a
  caught-up show comes back by itself when something airs, with the NEW badge and without Start Watching,
  because the user already follows it. Caught Up is the rest, grouped as **Coming** (next air date first),
  **No date yet** and **Ended**; an ended show offers Archive, so they do not pile up.
- **New Releases sits above Available, only for shows not being watched**: archived as completed, or on a
  paused source ([Notification System](#notification-system-new-content)). A new season of a watched show
  therefore arrives without asking first, and Watch Later is the answer for a season the user does not want
  yet.
- **Library's state filter is All | Want to Watch | Watching | Suspended | Archive**, with Suspended offered
  only while a show is suspended. It starts on Want to Watch and is remembered, which keeps the page about
  what to watch next without hiding the rest. It is pinned with the search and sort, because tabs that
  scrolled away would leave a sort on screen without the tab it belongs to.
- **Suspended is not a status.** It comes from the show's source and covers the status beneath it, so
  turning the source on puts the show back where it was. A watching show on a paused source leaves Watch
  Now, since it cannot be watched, and is listed under Suspended; a Want to Watch one stays under Want to
  Watch with a paused badge, so pausing a source does not take its shows out of the list of things to
  watch next.
- **Watch Later is on the Watch Now card and on every watching show's Library card**, or a caught-up or
  suspended show could not be put aside.
- **Update Progress changes only the position**, with a shortcut to the latest aired episode.

### Episode marks

A show's position (`currentSeason`/`currentEpisode`) says every regular episode up to it was watched and
none after it was. That is right for nearly every show, and wrong for three things: episodes that stand
alone and can be watched in any order (Black Mirror), an episode the user will never watch, which would
otherwise have to be called watched for the show ever to be caught up, and specials, which TMDB lists as
season 0, have a timeline of their own, and would all count as watched because every position is past
season 0.

**The position stays, and only the exceptions are stored.** A **mark** on one episode is an exception:
`watched`, `skipped` or `unwatched`, whatever the position says, or `cleared` for none. Since almost
everything is watched in order, most shows have no marks, and a Watched click
stays the small edit it is. A row for every watched episode would make the common case pay
for the rare one.

Both clients work out what marks mean, because Flutter has to without a server; the server stores and
merges them and works nothing out. The rules are in `src/lib/episodeMarks.ts` and `src/lib/utils.ts`, and
Flutter's `episode_marks.dart` and `ShowPayloadHelper`, held together by the `marks` and specials cases of
`test/fixtures/show-parity.json` and by `test/fixtures/episode-choices.json`.

| Episode | With no mark | `watched` | `skipped` | `unwatched` |
| --- | --- | --- | --- | --- |
| Regular, up to the position | watched | watched | skipped | unwatched |
| Regular, past the position | unwatched | watched | skipped | unwatched |
| Special | unwatched | watched | skipped | unwatched |

- **A regular episode** is one in a season numbered 1 or higher, including a season TMDB has named. A
  special is in season 0.
- **Skipped is neither watched nor remaining**, and never Up Next. It is only ever the user's explicit
  choice: starting at season 3 does not say the first two were skipped.
- **`unwatched` is a mark** because undoing a skip before the position would otherwise make the episode
  watched, which is untrue. Past the position undoing a skip clears it instead, because an `unwatched` mark
  would still stand once the position moved past it.
- **Remaining** is every aired episode that is unwatched, specials included unless they are set aside (below).
  Nothing remaining is caught up.
- **Marking never moves the position**, and nothing tidies marks the position has passed. A position written
  from worked-out state would be a progress edit nobody made, competing with real ones in sync.
- **A show with no TMDB data** has no episode list, so it has no marks, and caught up stays what the user says
  ([Show status](#show-status)).

**Up Next** is the first unwatched episode that has aired, looking in this order:

1. Regular episodes after the position.
2. Regular episodes up to the position. Only an `unwatched` mark puts one here, and the user should not be
   sent back to it while still moving forward.
3. Unwatched specials, oldest first, unless they are set aside. The oldest comes first even when a newer one
   is what brought the show back, and Skip all is the answer to old extras.

Watched on an Up Next from step 1 moves the position to it, which is safe because every episode passed over
has a mark. From step 2 or 3 it marks the episode watched (`getWatchedChoice`, Flutter's `watchedChoice`),
since `getWatchedProgressUpdate` leaves the position alone there.

**Specials** (`getProgressRecord` in `utils.ts`, held by the specials cases of `show-parity.json`):

- **A special never moves the position.** Placing specials into the episode order by air date would
  make the user watch or skip each one before going on.
- **Every unwatched special that has aired is remaining**, whenever it aired. One with no air date is left
  out, since it may not have aired. Counting only the specials that aired after the show was started would draw a
  line the user cannot see.
- **A show can be caught up with unwatched specials.** Becoming caught up records the newest thing that has
  aired, special or regular, in `lastAcknowledgedEpisode`, and while it is still the newest the unwatched
  specials are set aside: not remaining and not Up Next, and named only by the card's line. It is recorded by
  watching the last regular episode (Watched, or in Update Progress), by I'm Caught Up, and by Dismiss on New
  Releases. TMDB's season 0 often holds dozens of old extras, and this is what keeps them from holding a show
  in Available.
- **Anything that airs afterwards brings them back**: an episode, a season or a special. A new regular episode
  is Up Next; otherwise the oldest unwatched special is.
- **Watching a special means the user is going through them** (`watchingSpecials`, a synced show field), so
  they are not set aside. A new episode that airs meanwhile comes first, and once it is watched Up Next goes
  back to the next special rather than the show becoming caught up with them set aside. It ends when none is
  left unwatched (the last watched or skipped, Skip all), or with I'm Caught Up; otherwise finishing a later
  season would land in old specials. Skipping one changes nothing else. It is its own field because
  `lastAcknowledgedEpisode` already means the newest thing recorded on becoming caught up, and neither can be
  worked out from the other or from the marks.

**What the other show rules make of them:**

- **`isFullyWatched`:** nothing regular remaining. Skipped episodes do not prevent Completed, for a returning
  series too. Nor does an unwatched special: one the user ignored would otherwise make the show Finished
  Early, which silences its next season as well.
- **`hasNewContent`:** the newest episode to air, regular or special, is unwatched and is not the one recorded.
  The rules against notification fatigue ([Notification System](#notification-system-new-content)) count the
  regular episodes left and only the specials that aired after the one recorded, so old extras do not silence
  a new episode. New Releases labels a new special as one, not as an episode.
- **`getProgressRecord`, `getWatchedRecord`:** what an edit, or Watched on a card, writes to the specials'
  record (`lastAcknowledgedEpisode`, `watchingSpecials`), held to the fixture's `watchedRecords`.
- **`getRemainingCount`:** what a card says remains, held to the fixture's `remaining`. It counts regular
  episodes only, so old specials appear only in the card's specials line. While the user is going through the
  specials with no regular episode left, it counts the unwatched specials instead, and the line is hidden so
  they are not counted twice. Fewest Left sorts by it.
- **`getUpcoming`** shows a dated special as Coming, and the special brings the show back to Available when it
  airs.

**Seeing unwatched specials.** Specials set aside are never Up Next and do not stop a show being caught up, so
the card says they are there; otherwise "caught up" would hide them. An unwatched special here is one that has
aired and is neither watched nor skipped, set aside or not (`getCardSpecialCount`).

- **The card names them ("3 specials")** on Watch Now and Library, for a show that is being watched, caught up
  or not. It is a quiet line and not a badge: the show's place, its group and New Releases ignore it. One that
  is Up Next is not counted again. A tap opens Update Progress at Specials.
- **Update Progress** shows the number on Specials in the season list and in a line under I'm Caught Up that
  opens that list. A Want to Watch or archived show has it there only.
- **Skip all** skips the unwatched specials that have aired, leaving out one still to air so it is seen when it
  airs. **Unskip all** puts every skipped special back to unwatched, one skipped before it aired too, and
  leaves the watched ones. Each shows only when it has something to do, and both can show at once (old extras
  skipped, a new one aired), which is why Skip all does not turn into Unskip all.
- **I'm Caught Up** leaves the specials' marks alone, and sets the unwatched ones aside.

**Update Progress choices** (_Choices_ in `episodeMarks.ts`). Each episode shows its state, and choosing one
offers Watched up to here (the default, which moves the position), Just this one (a watched mark), Skip, and
on one watched or skipped, Not watched. A special has no position to set, so a tap on its row moves it to its
next state instead: unwatched, watched, skipped, and round again. Choices are collected and written together
on Save, with one Undo, and closing discards them.

- **Watched up to here on a skipped episode** watches it. Skips it passes stay, and I'm Caught Up clears none.
- **Moving the position back clears the `watched` marks after it**, since going back says the user is watching
  those again. `skipped` marks stay. Undo restores both.
- **A watched mark starts the show** (status watching), as a new position does, except on an archived show.
  Skip and Not watched leave the status alone. A Watch Later made elsewhere without seeing the mark, and later
  than it, still wins the status, because marks leave `progressVersion` alone.
- **It opens at Up Next**, with that episode in view: a special, a newly aired season, or an episode set back
  to Not watched; with nothing up next, at the position. The card's specials line opens it at Specials.
- **Save sends only what changed**, so a change of service is not a watch, and opening at a newly aired season
  is only a view.
- **Skip is only here**, not on cards, so a skipped episode shows as Skipped only where it can be undone.
  Dismissing a special from a card takes a tap on its specials line first.
- **Add Show leaves Specials out**, because its Last Episode does not say whether the specials before it were
  watched.

**Writing a mark.** Both clients:

- **Date a new edit after the stored one** (`max(now, stored + 1)`), because the clock can step back and the
  newest edit wins.
- **Set the show's `lastWatchedAt` with a watched mark**, and not with a skip. That edit of the show also makes
  a delete of the show elsewhere a collision for the user. A skip alone does not: the delete wins.
- **Clear `unwatched` marks the position moves over.** Watched clears one on its episode, and Watched up to
  here all it covers, or the episodes would go on being unwatched. Moving the position back clears marks too,
  rather than setting them to `unwatched`.
- **Record TMDB's episode id** from the stored episodes when the mark has one, because TMDB can renumber
  episodes and the id cannot be recovered afterwards. Acting on a renumbering is in
  [tvmaze.md](backlog/tvmaze.md#renumbering).

**Season 0's dates** are fetched with a show's details, like those of the seasons around the viewer's position
(`episodeDateSeasonTargets` and Flutter's `_episodeDateSeasonTargets`). A show whose stored details lack them, as
when they were fetched for a recommendation, has no specials that count until it is refreshed.

**Storage and sync:**

- **A mark is only ever set.** Removing one sets it to `cleared`, so there is no delete to sync. The state the
  position gives would not do, because it would still stand once the position had moved. Its id is derived from the show, season and episode, so two devices marking one episode make one row.
- **Sync:** the `episode_mark` entity, with `create` as its one action, which stores the mark or replaces its
  state. The newest edit of each wins by `updatedAt`, and the server refuses an older one. It leaves
  `progressVersion` alone, so a mark and a progress edit made apart both apply.
- **They live and die with their show.** A trigger deletes them with it on the server and on each device, as
  for recommenders, so that is not synced. The server refuses a mark whose show is gone, and the device drops
  it without a message, because the show's own delete or collision says what happened.
- **A show created again takes its marks along:** adding a profile back to a server, and keeping a show deleted
  elsewhere, queue them after the show, as for recommenders. Until then the authoritative snapshot pass leaves
  the marks of a show the server lacks, which it lost with the show.
- **They go with the edit of their show.** The web sends them in the show's `PATCH` (`marks`), and Flutter in
  its queued show `update` (`marks`), each dated when the edit was made. A position the server refuses as stale
  takes its marks with it, because moving back clears marks that would otherwise be lost with the position
  where it was; a refused device takes the server's marks with its position. Flutter queues marks with no
  edit of the show (a skip) as `episode_mark` creates, so a delete of the show elsewhere simply wins, where an
  edit of the show would be a collision for the user. Until its show update is sent, a device keeps its own
  marks of that show over the server's, as for any row with a change queued.
- **A position is never in season 0.** One from an old page, device or backup becomes `watched` marks on the
  specials up to it, where it is read (`specialsWatched`). A show added starts at S1 E0; an edit moves
  nothing.
- **Backups** carry them, for a shows-only backup too. A restore points each at its show's id and drops one
  whose show it left out. In a Merge the newest edit of each mark wins, whichever copy of the show did.
- **Flutter** adds them to a show's payload as it is read (`LocalDatabase.getShows`), so every rule sees them,
  and takes them out when it is stored or sent, so the table stays their only copy. The web gets them with
  the list of shows.

### Notification System (New Content)

Archived shows and watching shows (including those on Suspended services) can automatically surface as new on the Home page or Library tabs if TMDB signals a newer episode is available. New Releases lists only the archived and the suspended; a watching show is in Available with an episode left, and in Caught Up, grouped by what it waits for (`caughtUpGroups` in `src/lib/watchNowSections.ts`), without one. The next air date there is worked out from TMDB data (`getUpcoming`) and not the stored `nextEpisodeReleaseDate`, because a refresh keeps that date after TMDB withdraws it. This is evaluated against the `lastAcknowledgedEpisode` string (e.g., `S2E5`) to prevent re-prompting.

**Early Archive/Suspend Notification Rule**:
Watch Now and Library share one rule (`hasNewContent` in `src/lib/utils.ts`) to prevent notification fatigue.

1. If a show is manually archived before completion (`status === 'archived'`), we assume the user lost interest and **never** notify them of new episodes. Archiving records `completed` when every aired episode has been watched (`isFullyWatched`), returning series included, so a show archived with nothing left to watch is still told about its next season; announced seasons with no aired episodes do not count. An archived show's badge reads this stored status, so it always matches the Completed or Finished Early group it is listed under. Any status but `completed` counts as Finished Early, so no archived show is left out of both groups (`isCompletedArchive`).
2. For all shows (including suspended and archived shows), if the `unwatchedCount` is greater than 1, we quietly drop the "New Releases" badge.
   - _Side effect/Feature_: This ensures that when a completed show gets a new season, the user is notified exactly once (when episode 1 drops). Once episode 2 drops, `unwatchedCount > 1`, so the notification goes quiet until they start watching again.
3. A season that TMDB has only announced (`episode_count` is `0`) is upcoming context, not watchable content. A caught-up show in that state should still read as caught up and show the last watched episode; once TMDB has aired episode data for the new season, the show can surface as new content with the next episode in that season.
4. When cached TMDB season details include per-episode `air_date` values, aired counts use those episode dates rather than the season-level `episode_count`. Future-dated episodes are known schedule, not available content. A watching show is caught up after the last currently aired episode is marked watched, and comes back to Available only when the next episode's air date arrives.
   - For suspended shows, if the user was already behind when the service was suspended, they won't get bothered by new episode notifications.

### Sharing & Import Bundles

Anything the user can export becomes a "bundle" — a JSON payload tagged with a `type` discriminator at the top level. The same bundle format is used everywhere export/import is offered, and each import control recognizes every type, so one that belongs elsewhere gets an answer that says where rather than a parse error. In both clients a friend invite works in any of them, share codes import from Recs and Friend Network, and backups restore only from Manage Data.

The known bundle types are:

- `mytv-friend-invite` — a profile's `name` and `profileId`, used to add someone to the friend network.
- `mytv-recommendations-file` — a share code: one or more shows from a friend, generated by `/api/share/bundle`, or on the device by Flutter (`share_bundle.dart`, held to the same message by `test/fixtures/share-bundle.json`). It carries `v: 2`, the sender's `senderId` and `senderName`, the shows, and an `integrityHash`. See _Share codes_ below.
- `mytv-backup-shows` — output of `/api/export?type=shows`. Just the active profile's shows, with their recommender rows.
- `mytv-backup-all` — output of `/api/export?type=all`. The active profile's view of the database: shows, sources, recommendations, contacts, recommender rows, episode marks, profile row. `sources` is the list the profile uses: its own, or the shared `__household__` list while it uses that, and then `ownSources` carries its own list too. The profile row says which (`useHouseholdSources`), and carries Search for Matches. Despite its name, this is _not_ the entire SQLite database — it's a per-profile snapshot. The `mytv-backup-full` type is the actual server-wide backup.
- `mytv-backup-full` — output of `/api/export?type=full`. Every profile's data and the household's: profiles, shows, sources (both per-profile and `__household__`), recommendations, contacts, recommender rows, episode marks, private profile registrations with their use of the household list, and the share cross-references (received/sent/pending recommendations). The in-app equivalent of copying the SQLite database file. The export runs inside a single read transaction so the snapshot is point-in-time consistent. It also carries `caddyRootSha256`, the Caddy root certificate the server's devices trust, which a Replace takes so that a restore on a fresh install, whose Caddy has made a new authority, is reported as a change (`server/caddyRootChange.ts`); a Merge, and a backup without one, keep the server's.

**Backups made on a device.** Flutter builds `mytv-backup-all` and `mytv-backup-shows` itself from its local database (`clients/flutter/lib/src/backup/backup_export.dart`), so a profile can be backed up offline or when no server has ever seen it. The file is the server's format field for field: every row is rebuilt in the server's column shape (TMDB data as JSON text, flags as 0/1), the format version is `BACKUP_FORMAT_VERSION`, and the integrity hash uses the same canonical JSON, printed the way JavaScript prints numbers. `test/fixtures/backup-export.json` holds both sides to it: Flutter must produce its `expected` file, and the server must import that file and have the same columns as its rows, so a column added on the server fails the test until the device export carries it. Differences that import ignores: `schemaVersion` is the device's own schema number, and `instanceId`, `serverName` and `mdnsName` are the connected server's, or null for a profile only on the device. A full server backup needs every profile, so Flutter downloads it from the server instead.

**Restoring on a device.** Flutter's Merge & Update (`clients/flutter/lib/src/backup/backup_import.dart`) checks a backup as the server does (format version, then integrity hash) and merges it into the active profile by the rules of the server's additive import: shows and recommendations match by TMDB title, the media type and TMDB id together (a show or recommendation with no TMDB id matches the one here with its row id and media type, even if that has since been [found on TMDB](#find-on-tmdb), then by title ignoring case one of its media type that also has no TMDB id, so merging the same backup twice adds nothing), sources by name ignoring case, friends by row id and then by name ignoring case (so one renamed here since the backup is not added again under its old name), the profile's own rows win except that a newer backup show takes over watch state, and "Same as" / "Provided by" links follow their source to its id after the merge. `test/fixtures/backup-merge.json` holds both clients to the same result. The server's import writes its tables directly, but the device writes each change as a local edit and queues it for sync, so a device restore reaches the server and, from there, other devices. Sources are queued after the sources they link to, because the server refuses a link to a source it does not have. In the code: `readImportFile` sorts the picked file and runs the format and integrity checks, `mergeBackupIntoProfile` merges, `importBackupAsRecommendations` is Import as Recommendations, and Replace is `replaceProfileOnDevice` for a profile only on the device and `SyncOrchestrator.replaceProfileOnServer` for one on the server; `_importData` in `lib/main.dart` ties them to Manage Data (`lib/src/settings/manage_data_page.dart`) and the file picker. An export is delivered by `shareOrSaveFile` (`lib/src/device/native_share.dart`).

Bundles may be transmitted as raw JSON or wrapped in an ASCII-armored envelope (`-----BEGIN MYTV BUNDLE-----` / `-----END MYTV BUNDLE-----`) for easy copy-paste. `parseImportBundle` is the shared helper that unwraps either form and hands the caller a tagged object. `DataManager`, `ContactSheet` and `RecList` call it on what the user picks or pastes and act on `data.type`: opening Add Friend for an invite, calling `api.importShareBundle` for a share code or `api.importData` for a backup, or saying where the bundle goes.

**Share codes.** A Friends share is a message (`shareMessage` in `server/services/share.ts`): the shows listed readably, then the code in an armored block. A friend without MyTV can read the list, and someone sending to one can drop the block. The block is base64 of the code's JSON, because chat apps rewrite text (quotes, dashes, line breaks) and base64 gives them nothing to rewrite. The code carries an integrity hash of the rest of it, the canonical-JSON SHA-256 that backups use (`server/integrityHash.ts`), so a code damaged on the way is refused whole rather than imported wrong, and the user is told to have it sent again.

- **Nothing is signed or encrypted.** A friend is a name and a profile id, and a code is accepted from whoever it names as its sender if that sender is a friend. Anyone who has seen a profile id can make a code naming it, which allows nothing worse than unwanted recommendations. A secret shared with every friend would not prevent that, since any friend could forge a code too, so none is kept.
- **A code from someone who isn't a friend yet** names its sender, so the import offers to add them from the code: the server refuses it with `unrecognizedProfileId` and `senderName`, and the client opens Add Friend filled in (`src/lib/unknownSender.ts`, Flutter `import_ui.dart`). The user imports again once the friend is saved.

**Importing a share code.** The server's `POST /api/share/import` and Flutter's `ShareImportService` follow the same rules, so the two clients preview and import a code the same way. Accepting a household send (`POST /api/share/inbox/:id/accept`) imports with the same rules too (`server/services/shareImport.ts`), because a household send is a share code the server delivers: the sender's profile id plays the friend's part, and the sender is recorded as the recommender: the friend when the sender is one, and by the sender's profile name otherwise. Accept and decline delete the send, the accept in one transaction with its import, so the inbox holds only waiting sends and a page still listing a send handled elsewhere finds it gone rather than overwriting the outcome. The inbox list marks each show the accept would skip, from the same rule (`findExistingMatch`), so both clients can show it before the user accepts. Accept and decline need the server, because the outcome is decided there and matters now (what was skipped, or that the send was handled elsewhere), so neither client queues them offline: both keep listing the sends last loaded, with the actions disabled, and refuse one sent as the connection drops. What an accept creates reaches devices through sync. A send carries its shows (title, service, media type, TMDB id, poster) as they were when sent, as a share code does, rather than naming the sender's shows: a private sender's shows are not on the server, and a show the sender deletes afterwards still arrives.

- Each show in the code is one of three kinds. A _duplicate_ is already a recommendation (same TMDB title, or the same title ignoring case and surrounding spaces) or a library show (same TMDB title); it is skipped. Every match is within one media type (see [Titles: TV and movies](#titles-tv-and-movies)). A show _received before_ from this friend is imported again, because sending the same show again is a deliberate nudge, and the preview says so. Anything else is _new_ and imported. The preview and the import use the same rules, so the counts the user confirms are what happens. `test/fixtures/share-import.json` holds both clients to the same kinds and the same import.
- Every show in the code, duplicates included, is recorded in the received record (`received_recommendations`): "this friend sent me this show on this date." It is matched by the friend's profile id from the code, not the contact row, because deleting a friend and adding them again makes a new contact row. Rows are only ever created; nothing edits or removes them except deleting the profile.
- Receipts sync as the `received` entity, create only, applied with insert-or-ignore by id so replays change nothing. The server logs receipts and the recommendations it creates for device sync; Flutter queues its own and also seeds from `GET /api/share/received`, adding rows and never pruning them.
- The sender is recorded as a recommender (see _Recommenders_) of each new recommendation and of the recommendation or library show a duplicate matched: linked to the friend when the sender is one, and by name otherwise.
- A show's poster address is the sender's choice, and every device of the recipient's would load it, including addresses on the household network. An import keeps it only when it is a TMDB image address or the server's image proxy for one, exactly as built, and otherwise stores no poster (`readPosterUrl` in `src/lib/posterUrl.ts`, Flutter's `ShowPayloadHelper.readPosterUrl`; `test/fixtures/poster-addresses.json` holds both to the same answers). Both clients also check every poster when rendering it (the web's `PosterImage`, Flutter's `ShowPayloadHelper.posterUrl`), which covers rows written by any other path.

**Reviews.** A show's review is a rating out of 3, a "Suggest to others" flag and notes, set in the Notes dialog (web `ArchiveModal`, Flutter `show_dialogs.dart`). Shares carry neither the rating nor "Suggest to others": both are the sender's own judgement and stay in their profile, and a friend receives only the show.

- `shows.rating` holds 0–3 (0 unrated, 1 not for me, 2 OK, 3 liked it), or null, which also reads as unrated. It is not out of 5, because that is too many to choose between. The server refuses any other value from every entry point (routes, sync push and backup import), so no client can store a rating the UI cannot show. The stars carry a short label beside them, so one star does not read as "terrible", and tapping the current rating's star clears it, so a rating added by mistake can be taken back.
- `shows.suggestToOthers` is a boolean, synced like the other show fields. It is separate from the rating because liking a show and wanting to pass it on are different judgements.
- The dialog is titled "Notes & Review" and its card action reads **Notes**, because it is also how notes and a recommender go on a show still being watched, where "Review" does not fit. For the same reason saving does not need a rating. Its fields are Recommended by, the rating, Suggest to others and the notes. It opens from the Library card's Notes action, the Watch Now card's pencil (see _Show card actions_ in [ui-patterns.md](ui-patterns.md)) and Archive.
- The Share sheet's show picker has a "Suggestions only" switch in its label row, on both tabs, listing only shows marked "Suggest to others". It is offered only when the picker lists the whole library (Share from the Recs header): from Library share mode the picker lists the shows just chosen, and filtering them would only hide them. It starts on when any show is marked and is hidden when none is, so the picker never opens empty. Picked shows stay listed while it is on, so the "Select Titles" count matches what is shown. The [page filter](#page-filter) reads the same fields.

**Recommenders.** Who recommended a show or recommendation is one table of rows (`recommenders`, `src/lib/recommenders.ts`, Flutter's `recommender_rows.dart`), one per parent and person: the parent's kind and id, the friend's contact id when the person is a friend, and a name. One table for both kinds lets Accept copy rows from the recommendation to its new show, and sync and backups handle one shape. Rows rather than a list field on the parent, because two devices adding different people then both keep theirs. Rows sync both ways as the `recommender` entity and are only created or deleted, never edited.

- A row's id is derived from the parent plus the friend's contact id, or plus the name ignoring case and surrounding spaces, so two devices adding the same person make the same row and the second create is ignored by id. `test/fixtures/recommender-ids.json` holds the server and Flutter to the same ids. A row keeps its id when its friend is deleted.
- Deleting a show or recommendation deletes its rows, deleting a friend clears the link and keeps the friend's name, and renaming a friend, or storing them again by id, renames their rows, so a row's name is always the one to show. SQLite triggers do this on the server (`createRecommenderTriggers` in `database-migrations.ts`) and on each device (`LocalDatabase`), so every path that deletes or renames gets it without having to remember, and because every database applies the same deletes and renames, none of it is synced. A `REPLACE` does not fire the delete triggers, so a row stored again by id keeps its recommenders. A migration that rebuilds one of those tables drops their triggers and must recreate them.
- The server refuses a create whose parent is gone (`stale recommender create after its parent's delete`), because a row stored without its parent would never be removed, and stores a link to someone who is not one of the profile's friends as the name alone. It logs the row as stored, so devices pull the friend's current name. A device stores a pulled or snapshot row only when it has the parent. The snapshot pass adds the server's rows and, when authoritative, removes the device's that the server lacks, except those with a create still queued and those whose parent the server lacks: it lost them with the parent, which is still on the device only because it has a change queued or held.
- A parent created again takes its rows along: adding a profile back to a server, and keeping a show or recommendation deleted elsewhere, queue them after it. They follow the friends they link to, because the server keeps only the name of a link to a friend it does not have. A row refused because its parent is gone is dropped without a message, because the parent's own delete or collision says what happened.
- Accept copies the recommendation's rows to the new show before the delete takes them, and the server logs them after the show's create so a device pulls the show first.
- A backup restore points each row at its parent's and friend's ids after the import and drops a row whose parent the import left out. A link to a friend the backup does not carry, as in a shows-only backup, is kept when the profile still has that friend and is otherwise left as the name. The id is derived again unless nothing it names moved. `test/fixtures/backup-merge.json` holds both clients' merges to the same rows.
- The rows are set in the "Recommended by" field of both clients (see _The "Recommended by" field_ below). Flutter writes rows on the device and queues each create and delete. The web saves a parent's whole list (`PUT /api/recommenders/:parentKind/:parentId`), and the server works out which rows to add and remove, so a save queued offline still means "these people" when it is replayed; linking rows to a friend, or keeping them as text, is `POST /api/recommenders/relink`. A row's id says who it is, so changing its link removes the row and adds one under the new id.
- Where a name arrives without anyone choosing the friend (Import as Recommendations), it links to a friend only when exactly one friend of the profile has that name (`matchFriendByName`); otherwise it stays text, to be linked in the field.

**The "Recommended by" field.** One shared component in each client (`RecommendedByField`) sets recommenders in Add Title (with a Notes field beside it, so a show added on a friend's word records who and why from the start), Add Recommendation and the Notes dialog. Accept carries the recommendation's recommenders to the new show and its notes to the show's notes, and Undo puts both back; share-code import and household inbox accept record the sender. Friends often share a first name ("Dave"), which shapes how the field behaves:

- Typing lists every friend whose name matches, and "Use … as text". An entry links to a friend only when the user picks one, so a name is never guessed into the wrong friend.
- Every mistake can be undone from the entry. A text entry offers "Link to a friend…" and "Add as friend" (a name-only friend, which needs no share code and works offline); a linked entry offers "Unlink from friend"; any entry can be removed, which never touches the friend.
- Adding a friend whose name is text on other shows offers those shows, from the field or from Friend Network: "Is this Uncle Bob?" with each show ticked, and Clear all / Mark all. Linking all of them is the usual answer, so they start ticked; the list is there for the other Dave. This also relinks a friend deleted and added again, whose old entries were kept as text.

**Avoiding repeat sends.** The aim is narrow: do not send someone a share that holds nothing new for them. One or two repeats are fine, and the receiving side skips duplicates anyway, so the cost of a repeat is wasted attention, not bad data. That is why a send is warned about or filtered, and no fuller history (per-show badges, sent-versus-accepted status) is kept. The two share paths differ because the server knows a household member's lists and nothing about a friend's.

- _Household._ The marks and the filtering are keyed by the sender's show id, which a send names only in its request and the check's answer; the send stores the shows themselves. A recipient already has a show when it is in their library (archived included) or recommendations, as accept skips it for (`findExistingMatch`), or in a send still waiting in their inbox (`recipientHasShow` in `server/services/householdShare.ts`). `POST /api/share/household-check` reports that per recipient, and both clients mark the listed shows ("Alice has this") as recipients are picked, without hiding any, so the order of picking does not matter. `POST /api/share/send-local` uses the same rule to leave each show out of the send to a recipient who has it, creates no send for a recipient left with nothing, and returns who got a send and who was skipped; both clients say so, and keep the sheet open when nothing went to anyone. It runs on the server because both clients reach the same endpoint. Accept still checks, since a recipient can add a show between the send and the accept. The check sees only what has synced: a recipient's offline changes, or a profile kept on one device, are caught by accept instead. A sender therefore learns which of the shows they are sending are on another household member's lists; that is limited to the household and to those shows.
- _Friends._ A share code is text the user forwards, so the app cannot see who receives it. The Friends tab has an optional Tag Friends step after the shows are picked; skipping it checks and records nothing. The sent record (`sent_recommendations`) holds one row per show, per tagged friend, per send: the friend's profile id from the contact (not the contact row, which is replaced when a friend is re-added), and the show's media type, TMDB id and title (not a show id, which belongs to one profile and goes when the show is deleted). A show matches a row of its media type by TMDB id, or by title ignoring case and surrounding spaces, as a receipt matches (`isSameTitle` in `src/lib/titleIdentity.ts`, `title_identity.dart`; `test/fixtures/sent-summary.json` holds both to the same counts). Each tagged friend who already got some of the picked shows gets one line ("2 of 5 already sent to Alice"); when every show is a repeat it is a warning and the button reads Send Anyway, because re-sending on purpose is sometimes a nudge. The record is only as accurate as the tagging, which is accepted: it is a reminder, not proof.
- A Friends send is recorded when the user copies or shares the message, once per code, not when the code is built: Back from Bundle Ready drops a code, and one never copied went nowhere. The web records through `POST /api/share/sent`, which also logs the rows for devices; Flutter writes its rows on the device, offline included, and queues them.
- Sent rows sync as the `sent` entity exactly as receipts do: create only, insert-or-ignore by id, seeded from the sync snapshot and never pruned. Only deleting the profile removes them. A full server backup carries them; a profile backup does not, as it does not carry receipts.

**Household sends for private profiles.** A private profile keeps its data on its device, but the household can send to it and it can send. Its device registers it by identity only (name, picture and the device's name), and whether it uses the household source list, with `PUT /api/share/private-profiles/:id` on every sync, which also carries a rename, and only with the server it has settled (_Cross-system backup warnings_). Registrations live in their own table (`private_profiles`), not in `profiles`, so everything that reads the profile list, the device's "is this profile on the server" check included, sees no change, and sync refuses a private profile's own log as it refuses any profile the server does not have. Recipients come from `GET /api/share/recipients`, household profiles and registrations together, each marked `private`.

- Sending works the same from either kind of profile, because the send carries its shows. The server must know the sender, so a private device registers before sending.
- A household profile accepts on the server. A private profile's lists are on its device, so the server refuses its accept: the device marks the inbox from its own lists (`IncomingShowContext.existing`), imports with the share-code rules (`ShareImportService.importHouseholdSend`), and then reports the send received (`POST /api/share/inbox/:id/received`), which deletes it. If that report is lost the send is listed again, and accepting it again adds nothing, because what the first accept added is now a duplicate. The server's "already has this" check sees only a private recipient's waiting sends, so the device's import skips the rest.
- Choosing Sync with server for a private profile adds it with `POST /api/sync/profiles`, which deletes the registration in the same transaction and keeps the sends waiting to or from it. The request carries the profile's use of the household list, or the profile would leave the list without the user saying so. If the list has gone meanwhile, nothing is added and the device asks about its copy first. Deleting a private profile on its device removes the registration and its waiting sends, best effort. A registration left behind, by a device wiped or gone, is listed under the web's profile picker with Remove; a device that still has the profile registers it again on its next sync.
- A full backup carries the registrations with the sends that name them.

**Backup import — settings and source merge rules.** A profile import keeps the target profile's choice of source list: the backup's own list goes to the profile's own list, and its household list to the household list when the target uses that. A target using its own list takes the backup's household list when the backup has no own list, as in one from before profiles chose (`backupSourceLists` and `restoreSourceLists` in `server/routes/dataIO.ts`, ported to Flutter's `backup_import.dart`). A backup from before profiles chose has those settings as the old account's `householdSources` and `enableAI`, which its format upgrade moves onto its profile (`BACKUP_FORMAT_UPGRADES` in `server/backupFormat.ts`).

- _Replace_ means "the backup is the truth for what it carries, and nothing else changes." A shows-only backup replaces the profile's shows. A complete backup also replaces its recommendations, friends, each source list it restores (which can be the household list other profiles share), and Search for Matches, logged so the profile's devices pull it. Other profiles' own data is never touched. Replace raises the sync generations of what it replaced (see _Restores and wipes reach devices_ in [sync.md](sync.md)).
- _Merge_ means "fill in what's missing without disturbing what's there." For each source in the backup: if a row with the same name, ignoring case and surrounding spaces, already exists in the target list, the target wins entirely (including `suspendedAt` — the live system has the more current information); if it doesn't, the backup's row is inserted with its `suspendedAt` preserved. Search for Matches stays the target's.

_Import as Recommendations_ (the `recommendations` strategy) touches only recommendations: each backup show whose TMDB title (media type and TMDB id) is not in the library becomes a recommendation recommended by the import's recommender name, and when that title is already recommended the name is added to its recommenders. The name links to a friend by the single-match rule under _Recommenders_. The server and Flutter's device import are held to the same result by `test/fixtures/backup-recommendations.json`.

**Full backup import — multi-profile semantics.** `mytv-backup-full` carries every profile's rows plus the household's. Both strategies preserve the backup's id columns verbatim so FK references between rows (`shows.profileId`, `recommenders.parentId`, etc.) stay valid after restore. The per-profile importer mints fresh UUIDs because it only ever writes into the active profile, where there's no graph to preserve; the full importer cannot do that without breaking the cross-references.

- _Replace_ (full) wipes every table a backup carries (a title's details travel inside the shows and recommendations that use it) — `profiles`, `shows`, `sources`, `recommendations`, `contacts`, and all share cross-reference tables — then bulk-inserts from the backup. A single `db.transaction()` wraps the whole thing so a partway failure leaves the database untouched.
- _Merge_ (full) walks each profile in the backup and matches by id against the target. If found, the per-profile additive rules fire for that profile's rows (newer-wins for shows, target-wins for sources / recommendations on conflict). If not found, the profile row is inserted with its original id and every row that references it is inserted verbatim. A friend matches its own row by id first, so one renamed since the backup is not renamed back, then by name. A show, source, recommendation or friend that matches nothing keeps its id unless a row already has it, and then takes a new one, so a merge never overwrites a row it did not match. No restore inserts with `INSERT OR REPLACE` (`server/rowInserts.ts` offers only failing or keeping the row there), so an id this misses fails the restore instead of overwriting another row. Share cross-reference tables use `INSERT OR IGNORE` since their primary keys already enforce uniqueness. A renamed-then-recreated profile (same name, new id on the target) will appear twice after merge — that's an accepted trade-off for keeping the matching rule simple.
- Each restored profile keeps its Household Sources and Search for Matches. A backup from before profiles chose has them as account settings, which its format upgrade reads as the database upgrade did: the old `householdSources` on means every profile joins, dated to the backup, and `enableAI` off turns Search for Matches off. Either strategy deletes the household list when no profile uses it afterwards.

### Page filter

One filter, set from a button in the page header, narrows Watch Now, the Library and Recs to what
matches. It answers questions the lists cannot: "what did Sid recommend", "what did I like", "what would
I pass on". The rule is `src/lib/pageFilter.ts` and Flutter's `page_filter.dart`, held to the same
results by `test/fixtures/page-filter.json`, so the clients cannot drift on what "Liked" or "Recommended
by Sid" means. The sheet and button are `PageFilter.tsx` and `page_filter_sheet.dart`.

- **Groups.** Type (Both, TV, Movies), Recommended by (people), Rating (Liked, OK, Not for me, Unrated)
  and Suggest to others. The criteria are independent, so choices within a group widen the list (Sid
  _or_ Alex) and groups narrow each other (Sid _and_ liked). Type is one choice rather than pills,
  because TV and Movies together would mean both, which is no filter; a title with no media type counts
  as TV.
- **Pages.** Recommendations have no rating or "Suggest to others", so Recs reads only Type and
  Recommended by. Type applies only where both kinds are listed: Recs, and Library's All, Want to Watch and
  Archive (`library`). Watch Now has its own Movies tab, and Library Watching and Suspended hold only
  shows, so they are a page of their own to the filter (`libraryShows`). A Library search covers every
  state, so it is read as `library` whichever state is open, or Type could not narrow the movies it finds. A group a
  page does not read is hidden in its sheet and ignored, but keeps its setting for the pages
  that read it, and Clear on a page clears only the groups that page reads. A rating filter on Watch Now
  usually matches little, because ratings are mostly set on archiving; that is accepted to keep one
  filter rather than one per page.
- **Recommended by** reads the recommender rows (see _Recommenders_): a person is matched by friend id
  when the row has one, else by name ignoring case, so a name never added as a friend can be picked, and
  a friend and a text name that read the same are separate choices. The sheet lists only people who
  recommended something in the profile, so no choice matches nothing, and a picked person who no longer
  recommends anything (a friend deleted, a show removed) is ignored rather than leaving the filter stuck
  on someone the sheet cannot show.
- **Showing that it is on.** There is no room for active-filter chips under the header, so the button
  is tinted with a dot while the filter is on there, and an empty list says "Nothing matches your
  filter" with Clear in place of the page's empty copy. The empty state matters most: an empty page
  explained only by a small dot reads as lost data. Whether Library's Suspended is offered
  reads the whole library, so it does not vanish while the filter hides its shows.
- **Storage.** Per profile, on each device (web `localStorage`, Flutter's settings table), remembered
  across launches and not synced: it is a view preference, not data about a show, and other devices
  and household members have no use for it. The header indicator is what makes remembering it safe.

### Cross-system backup warnings

Every backup payload carries an `instanceId` — the per-database GUID stored in the `instance` table. A backup's GUID is never copied into a server, so two systems never share one. A profile import, by any strategy and from either client, leaves the server's GUID alone: one profile does not decide the server's identity, and devices learn of a profile restore through sync generations. A full backup's Replace from another system (a different GUID in the backup) gives the server a new GUID, because it now holds that system's data and is no longer the server its devices knew; a full Replace from the same system, a full Merge, and a backup without a GUID keep it. The mDNS announcement is republished with the new GUID (`refreshMdnsAnnouncement` in `server/mdns.ts`), because Bonjour sends the records it was given at publish time. The DataManager compares a full backup's GUID with the server's before opening the import-strategy modal and, when they differ, shows both and says what Replace will do.

A Flutter device that finds a different GUID at its saved address, at startup, on a manual connect or on any request, does not switch on its own: it stays offline and asks whether to switch to the server now there (`SyncResetPrompt.serverChanged`). Nothing reaches the new server before the user agrees, because a request can be made only with a `ServerClient`, and only `ServerConnectionService` makes one: `settledClient` once the opening negotiation (reading `/api/config`) found the server this device knows at the address, otherwise throwing `ServerIdentityMismatchException`, which callers treat as offline; and `negotiate`, for the server loading the session just reached, which may be one the user is switching to. `SyncClient` and every other request take a `ServerClient` rather than an address, so a new request path cannot skip the gate by building its own client from the saved address (a test builds one with `ServerClient.forTesting`, which the analyzer refuses outside tests). The check is one place rather than one per path because a single path that skipped it would be enough to decide the switch for the user: the new server answers "profile not found" for the active profile, and that makes it private on the device. Settled means the address answered as this server when last asked, and a full Replace changes a server's id while its devices stay connected, with no restart and no failed request to notice. So the server checks too: every request through a `ServerClient` carries the install id it is meant for in `x-mytv-instance-id`, and the server refuses one meant for another server with 409 before any route runs (`refuseOtherServer` in `server/instance.ts`). The device treats the refusal as the same mismatch and asks the switch question. A request without the header, such as the web app's, is served, because the web app is served by the server it talks to. A device settles the server once, when it connects; since HTTP keeps no connection to hold that result, every request carries it as the expected install id, and the server checks it as it handles the request. A check made only on the client cannot replace this: asking the server first leaves a gap a Replace can fall into, and reading the server's id from a response comes after the request has taken effect. Checking which device is calling is a separate question, authentication, which the server does not have (_Trust Model_ above). Anything that finds the server unreachable, and a refusal, drop the settled answer, so the next request negotiates again. Coming back to the foreground drops it and reloads the screen online, which negotiates at once, because the device may be on another network or the server may have been replaced while the app was in the background; waiting for a request would leave the connected dot stale for a private profile, whose sync never reaches the server. Switching remembers the new server. A profile this device used with the old server that the new one does not list becomes device-only, as described in [sync.md](sync.md); one the new one also lists, and that this device has never synced with it, is marked so its next sync asks the reset question (reload or keep this device's copy), because this device's copy came from elsewhere. Picking a server from discovery switches the same way.

Backups also carry the exporting server's `serverName` and `mdnsName` (`server/instance.ts`), so the mismatch warning can say where a backup came from. They are labels for people, not identity.

Every export carries an `integrityHash`: SHA-256 of the backup's canonical JSON (keys sorted at every level, array order kept), so any reader that parses and re-serializes the file computes the same value regardless of field order. `POST /api/import` takes `{ backup, strategy, recommenderName }` with the file untouched under `backup`; import options must never be merged into the backup, because the hash covers every field in it. The format check runs first, then the hash check. A backup whose hash is missing or doesn't match is refused before any data changes (tests in `server/tests/backupImport.test.ts`).

The DataManager also adds a two-tap confirm to the most destructive combo (Full backup + Replace strategy) — the first tap turns the Import button red and changes its label; the second tap commits. The existing single-profile and merge flows use the regular one-tap import.

### Library Integrity

When users search for new shows, the system always queries the user's library first, checking TMDB title matches (media type and TMDB id) to filter out duplicates before they can be added. A show entered by hand has no TMDB id, so a title of the same media type already in the library (ignoring case) is only pointed out, not blocked, because titles can repeat (a remake, a foreign original).

### Build-time constants

`vite.config.ts` injects a small set of `__APP_*__` constants from `package.json` so the bundle ships with the right version and repo URL without hand-edits in components:

- `__APP_VERSION__` ← `pkg.version` — used by the About modal in Settings.
- `__APP_BUILD__` ← `git describe` of the build's commit — shown with the version.
- `__APP_REPO_URL__` ← `pkg.homepage` — used by the "View on GitHub" link in the same modal.
- `__APP_NOTICES_URL__` ← where the server serves the web app's third-party notices — linked from the same modal.

The server's first log line gives the same version and `__APP_BUILD__` stamp (`server/buildInfo.ts`): the server's own build (`vite.server.config.ts`) and the Electron main process build define the two constants as well, and a checkout run through tsx reads `package.json` and asks git when it starts. The line naming the Flutter web build gives its stamp and id from the `build.json` beside it, or says it has none, since installed apps are then never offered it as an update.

Type declarations live in `src/vite-env.d.ts`. Adding another constant means editing the `define` block (and, for one the server reads, the main process's and `vite.server.config.ts`'s), the `.d.ts`, and `package.json` when the value comes from there. Don't hardcode versions or repo URLs in JSX — extend this list instead so `package.json` stays the single source of truth.

The Flutter client uses the same product metadata through a checked-in generated file at `clients/flutter/lib/src/generated/app_metadata.dart`. Run `npm run gen:flutter-metadata` after changing `package.json` version or homepage values; the generator rewrites that Dart file from the root package metadata, and `flutterMetadata.test.ts` fails until you do. The file is committed so direct `flutter run` from `clients/flutter` continues to work without an npm step. `npm run release` regenerates it when it sets the version.

**Shared messages**: messages the server, the web app and Flutter must word the same live in `shared/messages.json`: the share import refusals and unknown-sender prompt, the Add Friend refusals, and the backup restore refusals. The server and web import the JSON through `src/lib/sharedMessages.ts`, whose `fillMessage` fills `{name}` placeholders. Flutter reads the committed `clients/flutter/lib/src/generated/shared_messages.dart` (`SharedMessages`). After editing the JSON, run `npm run gen:shared-messages`; `shared_messages_test.dart` fails until you do. Only messages that must match belong there: each client words its own screens.

**Release pipeline coupling**: `.github/workflows/build-electron.yml` fires on tags matching `v*` and builds every package into a draft GitHub release. Cut a release with `npm run release` ([RELEASE.md](RELEASE.md)), which sets `pkg.version`, regenerates Flutter's metadata and tags the same commit, because Vite reads `pkg.version` at build time: a tag pushed without the version bump builds installers that disagree with their release name.

### Pull-to-refresh and portal'd modals

`PullToRefresh` (the wrapper that lives in `App.tsx`) listens for touches on the scroll container and increments `refreshKey` on a successful pull, which re-mounts the active tab. React synthetic events bubble up the **React** tree even when a child is rendered through `ReactDOM.createPortal`, so a touch inside a portal'd modal (`AddShowModal`, `SourceManager`, `DataManager`, the About dialog, ...) would otherwise reach the wrapper and trigger a refresh — which would then unmount the modal as a side-effect of remounting Settings.

`handleTouchStart` in `src/components/PullToRefresh.tsx` filters this out by rejecting any touch whose `target` isn't a DOM descendant of `containerRef.current`. Portal'd content lives in `document.body`, so the `contains()` check naturally excludes it. New modals don't need any per-component opt-out; they just need to use the existing `Portal` helper. Keep the `containerRef.contains(...)` guard in place when modifying that file.
