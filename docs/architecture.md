# Architecture

This document holds MyTV's detailed rules and the reasons for them. For an orientation, see
[PROJECT_OVERVIEW.md](PROJECT_OVERVIEW.md); for the rules for shows, see [shows.md](shows.md); for
sync, see [sync.md](sync.md); for running and packaging the server, see [hosting.md](hosting.md); for UI
interaction patterns, see [ui-patterns.md](ui-patterns.md).

## High-level shape

MyTV is a server and the clients that use it:

- **Server** (`server.ts`, which loads `server/main.ts`): Express, serving the API and both web apps. A
  checkout runs it through tsx; the packages run a built version.
- **Web app** (`src/`): React and Vite. It works through the server's API and keeps no copy of the
  library.
- **Flutter app** (`clients/flutter/`): keeps its own SQLite database, works without a server, and syncs
  with one when it is connected.
- **Desktop app** (`electron/main.ts`): Electron, packaging the server and both web apps for Windows, Mac
  and Linux desktops.
- **Database**: always SQLite, `mytv.db` on the server and a local database on each Flutter device.

**The Flutter app is local-first.** Each device's database is a real copy, so the app is fully usable with
no server and no network. A server is optional to it: when there is one, it coordinates sync between
devices, exports backups of every profile, lists the household's profiles and serves the web apps. The web
app is the opposite, with the server's database as its only copy; what it can do offline is under
[Progressive Web App (PWA) & Offline Availability](#progressive-web-app-pwa--offline-availability).

Flutter is the installed client: phones install its web build from the server (see [Flutter web
build](#flutter-web-build)), or open it in a browser. The same code compiles as a native app, which is
used in development; no native build is released, so what the docs say of native builds applies only
there. Desktops use the React web app in a browser.

## Trust Model

There is no login. Anyone who can reach the server picks a profile, and any device on the network can join
and sync one; the household network is the trust boundary. A join password or an approval step for devices
would keep nothing out, because the web app and the rest of the API are open to the same network. For
access from elsewhere, use Tailscale or similar. It is not suitable for untrusted or internet-facing
hosting, which would need logins the server verifies.

The boundary holds only if a browser inside the network can't be turned against it. A web page someone in
the household opens can point a domain name of its own at the server's address (DNS rebinding), and the
browser then treats the page and the server as one site. So the server answers only requests made to one of
its own names (`refuseOtherHost` in [server/hostCheck.ts](../server/hostCheck.ts)), on every port that
serves the API or a web app:

- any IP address, and `localhost`;
- `MDNS_NAME` and the machine's own name, under `.local` and `.home.arpa`, both reserved for home networks,
  so no outside page can own a name there;
- the HTTPS names, and anything listed in `ALLOWED_HOSTS`.

API routers match paths case-sensitively (`server/apiRouter.ts`), so the checks that run before the routes,
such as the protocol check, see the same path the routes match.

The server refuses to start if `AUTHORIZATION_REQUIRED=true` or `MYTV_DEVICE_JOIN_PASSWORD` is set, because
an operator who set one expects protection the server does not have.

## Major Subsystems

### Authentication & Identity Model

A request names only its profile, by its id in the `x-profile-id` header. There are no accounts: everything
on a server belongs to its one household. Shows, recommendations and sources belong to a profile id, and the
household source list to its sentinel id (see _Source scoping_ below).

**A route that acts as a profile checks it first.** A request that names no profile is refused with a 400,
and one naming a profile the server has no row for with a 404 (`profileNotFound`, and `takenLocal` as in
[sync.md](sync.md#when-the-server-no-longer-has-a-profile)). Without the check, a request for a deleted
profile would write rows under an id no profile list shows.

- **Each route declares its check** by how it is added (`server/auth.ts`), and
  `server/tests/profileCheck.test.ts` fails on a route that is neither checked nor listed as taking no
  profile. The routes that take none are about no one profile: the profile list, a profile named in the
  path, TMDB lookups.
- **Two exceptions.** Household send routes also accept a registered private profile (_Household sends for
  private profiles_), and `POST /api/sync/profiles` accepts the profile it adds.
- **The web app leaves a profile that is gone** for the profile chooser, saying why (`PROFILE_GONE_EVENT` in
  `src/lib/api.ts`, handled in `AuthContext`).

### Database Schema

Core entities:

- **Profiles**: Represents an end user. Includes `name`, and its picture as `initials` and `color`, which
  each client draws itself (`src/lib/profileAvatar.ts` and Flutter's `profile_avatar.dart`, held together
  by `test/fixtures/profile-avatar.json`). Null `initials` means the name's own, so a rename updates them.
- **Titles**: What TMDB says about a show or movie, one row per media type and TMDB id, shared by every
  profile that has it, on the server and on each Flutter device: its name, poster, air dates, season and
  episode totals, and stored details (`tmdbData`). See _TMDB data is stored, not looked up_ below.
- **Shows**: The primary object, one row per profile and title. Contains the TMDB id, user watch state
  (`currentSeason`, `currentEpisode`, `status`), rating, and comments. The title's stored details carry
  the show's current watch providers for `TMDB_WATCH_REGION` and its original networks. A show's `service`
  is the user's choice: when a show is added, both clients suggest it by matching those providers and
  networks against the profile's sources (`suggestServices` in `src/lib/sourceGraph.ts`, Flutter's
  `SourceHelper`). It is filled in only when exactly one source matches. With several, the user chooses;
  with none, TMDB's top provider is shown as a hint and not filled in, because it may be a service the
  user does not have. A TMDB refresh never changes a show's service.
- **Sources**: Represents the streaming services (e.g., Netflix, Hulu) the user has access to. Sources can
  point at one another in two ways: `aliasForSourceId` for true synonyms like `HBO Max` and `Max`, and
  `providedBySourceId` for channels that ride on top of a base provider like DirecTV, Fubo, or YouTube TV.
  Availability flows through that chain, so suspending a base provider also suspends the channels mapped
  to it, while deleting the base provider clears the relationship and leaves the child source standing on
  its own again. Sources can be scoped per-profile or shared across the household — see _Source scoping
  (per-profile vs household)_ below.
- **Recommendations**: Hand-curated or received recommendations for new shows, storing title, notes and
  the TMDB id. Its poster and stored details (`tmdbData`) are its title's, like a show's; its card shows
  them as year, seasons, rating and where the profile can watch it. A recommendation's `service` is where
  the recommender watches it, which says nothing about where this profile can, so neither the card nor
  Accept reads it as the profile's service; see
  [Where a recommendation can be watched](shows.md#where-a-recommendation-can-be-watched).
- **Recommenders**: Who recommended a show or a recommendation, one row per parent and person, linked to a
  friend when the person is one. See _Recommenders_ below.
- **Contacts**: Stores links to other user profiles to enable sharing or recommending. Profile-scoped:
  each profile keeps its own friends list, each friend a name and, when they use MyTV, their profile id.
  No profile is its own friend: the contact routes refuse that link, and sync and restores keep such a
  friend by name alone (`server/friendLink.ts`). Bob's friends aren't visible from Alice's profile, even
  on the same server.
- **Instance**: A server-wide singleton row carrying a per-database GUID. Populated lazily by
  `server/instance.ts:getInstanceId()` on first read. Embedded in every backup payload so the import flow
  can warn when a backup looks like it came from a different MyTV install — see _Cross-system backup
  warnings_ below.

### Schema evolution

Two goals shape this subsystem:

1. **Schema changes don't require users to reinstall.** The database is the user's library — a schema
   change is a refactor, not a reset.
2. **Backups restore without losing or mangling data.** A backup is either read correctly or refused with
   a clear message, never imported half-understood.

The moving pieces in service of those goals:

- **`buildBaseSchema(db)`** in [database-migrations.ts](../database-migrations.ts) constructs the latest
  schema in an empty database. A fresh install and an upgraded install must end with the same schema, so a
  migration's change goes into `buildBaseSchema` too.
- **`applyMigrations(db, targetVersion?)`** is the ladder of forward-only evolutions. Each rung takes a
  database from v\_(N-1) to v_N. The optional `targetVersion` stops the ladder early, so a test can check
  one migration against a database built at the version before it.
- **`server/rowInserts.ts`** is the one place a show, source or recommendation row is inserted. It writes
  every column, with its own default for one the caller leaves out, because an upgraded database keeps the
  column defaults it was created with, and passes the title details a show or recommendation came with to
  the shared `titles` row; a column added to a row type in `server/db/types.ts` needs a default there.
- **`BASELINE_SCHEMA_VERSION`** is where the ladder starts: the schema `buildBaseSchema` had at MyTV's
  first public release. A database older than the baseline is refused at startup rather than reset,
  because it may be the only copy of a household's data. Flutter's local database has a baseline of its
  own (`LocalDatabase.baselineSchemaVersion`), except that a device database older than it starts again
  empty, because a phone has no operator to move the file aside. Backups from before that release are
  refused too (`OLDEST_RESTORABLE_BACKUP_FORMAT`).
- **`backupFormat`** on every export, set from `BACKUP_FORMAT_VERSION` in
  [server/backupFormat.ts](../server/backupFormat.ts), is the backup's own version, separate from the
  schema version.

At startup, [server/db.ts](../server/db.ts) detects whether the database is empty and picks one of two
paths: fresh installs call `buildBaseSchema` and stamp `user_version = LATEST_SCHEMA_VERSION` directly;
existing installs run `applyMigrations` to climb whatever ladder rungs they're missing. A database at a
version newer than `LATEST_SCHEMA_VERSION`, left by a newer MyTV after a downgrade, is refused at startup,
because this code would write tables it does not know.

**Backup format versions.** A backup is a JSON document that import reads field by field and merges into
the live tables, not a copy of the database, so most schema changes leave it alone. The format version
goes up only when an export changes in a way import can't read as-is: a field renamed or removed, a value
whose meaning or units change, or data restructured. Adding an optional field doesn't bump it, because
import treats missing fields as absent. On import, `upgradeBackupFormat` runs before anything else. The
web app also learns the newest format from `/api/config` (`backupFormat`) and refuses a missing or newer
one before asking how to import it; the server's check is the one that counts.

- A backup with no `backupFormat` predates format versioning and is refused as too old. So is one below
  the oldest supported format.
- A backup with a newer format than this copy of MyTV knows is refused, because older code could silently
  drop or misread what it doesn't understand.
- An older but supported backup is brought up to the current format by one upgrade step per bump
  (`BACKUP_FORMAT_UPGRADES`), each a plain function on the JSON. A step that meets data it can't convert
  stops the import before anything is written.

The format number means the same thing to every client, while each client's database has its own schema
numbering (the server and Flutter count separately). `schemaVersion` is still written for diagnosis;
import does not read it. The reminder to bump the format sits next to `LATEST_SCHEMA_VERSION`, so the
question comes up whenever a migration is added.

**Migration-authoring convention**: each rung evolves a v\_(N-1) database to v_N and may assume that
pre-state already exists. Migrations should not construct missing tables from scratch — that's
`buildBaseSchema`'s job, and a migration that quietly creates what it expected to find hides a broken
upgrade. Use `CREATE TABLE IF NOT EXISTS` only for _new_ tables a migration is itself introducing.

### API protocol

The server and its clients agree on one API protocol: the shapes of requests, responses and sync payloads.
Its version lives in [shared/protocol.json](../shared/protocol.json), read by the server, the web app and
Electron, and generated into Flutter's `ApiProtocol` by `npm run gen:shared-messages`.

- **Every request names it**, in the `x-mytv-protocol` header.
- **The match is exact.** The server refuses a request that names another version, or none, with a 409
  saying which side needs updating (`refuseOtherProtocol` in [server/protocol.ts](../server/protocol.ts)).
  Nothing is done for a refused request, so the client keeps it queued.
- **A few paths answer any version.** `/api/config` reports the server's version, so a client can find out
  what it's talking to. The image proxy and the Caddy root certificate are requested by the browser itself,
  without the header.
- **The client says which side to update**: the web app in its offline indicator, Flutter in a sync banner,
  which offers a reload on the web build.

**When to bump the version.** When a change can't be read as it is by the other side: a field renamed or
removed, a value whose meaning or units change, or a new kind of sync row. A new optional field doesn't need
one.

**What a bump needs.** Each side converts what it has stored, so old shapes never travel:

- a server migration converts its rows and the sync log;
- a Flutter upgrade step converts the device's rows and queued changes;
- a step in `QUEUED_REQUEST_UPGRADES` ([src/lib/offlineQueue.ts](../src/lib/offlineQueue.ts)) converts the
  web app's offline queue. A queued request is sent as the version it was written under, so one whose step
  is missing is refused rather than read in the new shape, and the user is told it was not saved.

Nothing adapts an old shape at runtime. Accepting a range of versions would mean code on both sides that
reads old shapes, kept for as long as an old copy might still be running.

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

### Show rules

What makes two titles the same, how movies work, what a show's status means, what Watch Now and Library list,
episode marks and specials, what counts as new, and the page filter are in [shows.md](shows.md).

### TMDB key on devices

The Flutter app searches and refreshes from TMDB itself, even when the server is unreachable, so it needs
a TMDB key on the device. A server can give devices its own `TMDB_API_KEY` (`GET /api/tmdb/client-key`),
which each stores on the device (_What is stored where_ below).

This is opt-in. `PROVIDE_TMDB_KEY_TO_CLIENTS=true` in the server's settings allows it; with any other
value, or none, the server refuses the request. `.env.example` keeps the variable commented so operators
see the option without enabling it by accident. `/api/config` says whether the server provides a key
(`canProvideTmdbKey`).

- When the app reaches a server that shares its key and the device has none, it copies the server's and
  says so (`_copyTmdbKeyIfMissing` in `lib/main.dart`). It looks each time it loads its data from the
  server, once there is a profile, because the web build is connected to its server from the start and has
  no connecting step.
- A key the user removed is not copied again (`SecureSettingsService.tmdbApiKeyWasRemoved`), until they
  set or fetch one or clear the device's data.
- A key already on the device is never overwritten automatically.
- Local Configuration has a button that fetches the server's key, for a user who cleared theirs or whose
  server's key changed. Replacing a key asks first.
- The device then uses its own copy, so a key changed or no longer shared on the server does not change
  the one on the device.

### Hosting and packages

How the server is run, packaged and reached. The details are in [hosting.md](hosting.md):

- **[Local App Hosting](hosting.md#local-app-hosting-household-instance)**: the server listens over plain
  HTTP, and Caddy on the same machine gives the Flutter build the HTTPS address phones install it from.
  Also there: `.local` names, how a device is given that address and trusts Caddy's certificate, and what
  happens when the certificate changes.
- **[Desktop App](hosting.md#desktop-app-electron)**: the Electron package, which is the server on Windows
  and Mac, with a control window, settings, a tray icon and travel mode. Each package carries Caddy and
  the Flutter build.
- **[Headless Linux server packages](hosting.md#headless-linux-server-packages)**: a `.deb` and a tarball
  for Linux machines and Raspberry Pis without a desktop.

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

The desktop app's folder is Electron's `userData`, named after `name` in `package.json` (`mytv`): Electron
reads `productName` only at the top level, and MyTV sets it only in electron-builder's `build` section.
Adding a top-level `productName` would rename the folder, and existing installs would start without their
data.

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

Sync is between the Flutter app's copies of a profile, one on each device, and the server's. A device
saves each change to its own database and queues it as an operation. A sync pulls what the device missed,
pushes the queue, and then refreshes from the server's rows. The server settles conflicts by rule where it
can (the newest edit wins field by field, watched progress and sources are versioned, and deletes leave
tombstones), and what no rule can settle is held for the user to decide. The web app takes no part,
because it keeps no copy of the library.

The rules are in [sync.md](sync.md), along with server discovery, which profiles a device holds, private
and waiting profiles, who a profile belongs to, and how restores and wipes reach devices.
[sync-scenarios.md](sync-scenarios.md) has the end-to-end cases.

### Web app state: LibraryContext and RecsContext

`src/lib/LibraryContext.tsx` is the single owner of the active profile's shows and sources in the web app,
read through `useLibrary()`. `RecsContext` does the same for recommendations, friends, recommenders and the
household inbox. Pages don't fetch their own copies, so a change made on one page shows on the others, and
whether a show's source is suspended is worked out in one place (`isSuspended` on each show).

Changes are optimistic: each applies to the shared list first and is then sent.

- **Order.** Show saves go out one at a time, and so do source saves, so overlapping changes reach the
  server in the order they were made. Each change starts from the latest list rather than the one on screen.
- **Failure.** A failed change undoes only itself (`src/lib/listRollback.ts`), so it does not wind back
  another made while it was in flight, and the list is fetched again.
- **Adding.** The client makes the id, so the row is listed at once, offline as well. Accepting a
  recommendation adds a show the same way, with a request of its own.
- **Offline.** Each change, and each rollback, also replaces the saved copy of that list
  (`saveOfflineCopy`), so a reload while offline still shows it.
- **After a replay.** Both contexts fetch again on `mytv-force-refresh-data`, which follows the offline
  queue being sent, to show what the server made of the queued changes. The page is not reloaded, because
  that would lose what the user is typing and their place.

### Progressive Web App (PWA) & Offline Availability

What the web app can do while the server can't be reached. It keeps no copy of the library, only saved
answers and queued writes in `localStorage`, which work the same over HTTP and HTTPS.

- **No service worker**: The web app registers none. Browsers run one only over HTTPS and on `localhost`, so
  with one the app would open without the server there and nowhere else. A computer that wants MyTV without
  the server installs the Flutter build. Builds before 2026-12-07 registered one, and both `src/main.tsx` and
  the server's `/sw.js` (`server/main.ts`) remove it. Both are needed: a browser whose old worker still
  serves the old page never runs the new `main.tsx`.
- **Local Image Proxy**: `/api/image-proxy` fetches TMDB images and keeps them in the cache folder
  (`CACHE_DIR`). It needs no profile and anyone who can reach the server can call it, so it fetches only TMDB
  image addresses: an open proxy would let them read addresses only the server can reach
  (`server/routes/imageProxy.ts`).

#### Offline Sync & Request Queuing

`fetchWithAuth` in `src/lib/api.ts` decides what a request gets when the server doesn't answer. The aim is
that the user can go on marking episodes watched through a dead zone, where the browser says it is online
and the server can't be reached.

- **Reads** answer from the last saved response for that path. Copies are kept per profile, because most
  lists differ by profile and a shared copy would show one profile's shows to another. A read that times out
  while the server still answers others, with nothing saved, fails rather than showing an empty list.
- **Writes** are queued. While anything is queued, a new write goes behind it rather than to the server, so
  an older edit can never land after a newer one.
- **Unreachable or only slow.** A failed connection, or two slow checks in a row, marks the server
  unreachable, so later requests don't each wait out a timeout. One slow answer does not: the write is queued
  and the queue sent again straight away. A 502, 503 or 504 without the server's JSON error comes from a proxy
  (Caddy answering while MyTV is down), so it counts as unreachable. A light ping then runs until the server
  is back.
- **Online-only requests** mean nothing unless the server answers now: household sends, share codes, searches,
  backup import and export, Delete All My Data, and switching household sources. They fail with a message
  instead of being queued, because a replay would act after the user was told the outcome. One that times out
  says it may still go through. The screens check the server when such a step opens (see
  [ui-patterns](ui-patterns.md#steps-that-need-the-server)).

**Replay** (`processSyncQueue`) sends the queue in order once the server is reachable. One tab replays at a
time, and a request is removed only once the server has answered it, so a tab closed partway loses nothing.
The claim is kept in `localStorage`, since the Web Locks API exists only over HTTPS. Stored requests that
can't be read are set aside rather than lost (`src/lib/offlineQueue.ts`).

- **Answers.**
  - A success removes the request.
  - No answer, a proxy's error page, or a failure that may pass, such as a full disk
    (`isTransientDatabaseError` in `server/db.ts`), leaves it queued. So does a protocol refusal that
    updating either side would fix.
  - Any other refusal drops it, since it would only fail again and hold up the requests behind it. The user
    is told how many changes were not saved, and why (`ReplayRefusal`).
- **Sent twice is harmless.** A request that timed out may have been applied, and two tabs can both send one.
  So a repeated create, whose id the page made, changes nothing; a delete of a missing row succeeds; a
  repeated edit carries the same edit time; and a stale refusal of a progress edit the show already holds
  counts as sent.
- **Edit time.** Each queued request carries the time it was made (`src/lib/replayHeaders.ts`), and the edit
  routes give each field to its newest edit (_Newest edit wins field by field_ in [sync.md](sync.md)). A live
  request carries none and applies whole.
- **Restores.** Each queued request also carries the sync generations it was made under. The server refuses
  one whose data was restored or wiped since (`refuseReplayAfterRestore` in
  `server/services/syncGenerations.ts`), so a change made to data the user never saw is not applied to the
  restored rows. Flutter asks its user instead (scenario 15 in [sync-scenarios.md](sync-scenarios.md)); the
  web app has no copy of its own to keep apart, so it reports the change as not saved.

### Flutter web build

The Flutter client also builds for the browser (`npm run build:flutter-web`, output in
`clients/flutter/build/web`). It is the installed client on phones, because a native app can be put on an
iPhone only through
Apple's paid developer program or by re-signing it from a Mac every week, and on Android only by
sideloading. Remaining work is in [backlog/flutter-web.md](backlog/flutter-web.md). It runs the same code
as the native builds, with the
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
  ([HTTPS through Caddy](hosting.md#https-through-caddy)).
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

### Sharing & Import Bundles

Anything the user can export is a "bundle": JSON with a `type` at the top level. It travels as raw JSON
or in an armored block (`-----BEGIN MYTV BUNDLE-----` / `-----END MYTV BUNDLE-----`) that can be pasted
from a message.

| Type | Holds |
| --- | --- |
| `mytv-friend-invite` | A profile's `name` and `profileId`, to add as a friend |
| `mytv-recommendations-file` | A share code: shows one person sends another |
| `mytv-backup-shows` | The active profile's shows, with their recommenders and episode marks |
| `mytv-backup-all` | One profile: its shows, recommendations, friends, recommenders, episode marks, sources and settings |
| `mytv-backup-full` | Every profile's data and the household's: all of the above, private profile registrations, and the sent, received and waiting shares |

- **Each import control takes the types that belong to it** and says where the others go. In both clients
  a friend invite works in any of them, share codes import from Recs and Friend Network, and backups
  restore only from Manage Data.
- **`mytv-backup-all` is one profile, not the database.** Its `sources` is the list the profile uses.
  When that is the household's, `ownSources` carries the profile's own list too.
- **`mytv-backup-full` is the in-app equivalent of copying the database file**, read in one transaction
  so it is consistent. It also carries `caddyRootSha256`, the Caddy root certificate the household's
  devices trust. A Replace takes it, so that restoring onto a fresh install, whose Caddy has made a new
  authority, is reported as a change (`server/caddyRootChange.ts`).

#### Share codes

A Friends share is a message: the shows listed readably, then the code in an armored block
(`server/services/share.ts`, Flutter's `share_bundle.dart`; `test/fixtures/share-bundle.json` holds both
to the same text). A friend without MyTV can read the list, and someone sending to one can drop the
block. The block is base64 because chat apps rewrite quotes, dashes and line breaks. The code carries the
same integrity hash as a backup, so one damaged on the way is refused whole, and the user is told to have
it sent again.

- **Nothing is signed or encrypted.** A friend is a name and a profile id, and a code is accepted if the
  sender it names is a friend. Anyone who has seen a profile id can make a code naming it, which allows
  nothing worse than unwanted recommendations. A secret shared with every friend would not prevent that,
  since any friend could forge a code too.
- **A code from someone who isn't a friend yet** names its sender, so the import offers to add them, with
  Add Friend filled in. The user imports again once the friend is saved.

#### Importing a share code

The server (`server/services/shareImport.ts`) and Flutter's `ShareImportService` follow the same rules,
held together by `test/fixtures/share-import.json`. The preview uses them too, so the counts the user
confirms are what happens. Every match is within one media type
([Titles: TV and movies](shows.md#titles-tv-and-movies)).

| Kind of show | When | Import |
| --- | --- | --- |
| Duplicate | Already a recommendation (same TMDB title, or same name ignoring case and surrounding spaces) or a library show (same TMDB title) | Skipped |
| Received before | This friend sent it before | Imported, because sending it again is a deliberate nudge; the preview says so |
| New | Anything else | Imported |

- **Every show is recorded as received**, duplicates included (`received_recommendations`). A row is
  matched by the friend's profile id, not the contact row, because deleting a friend and adding them
  again makes a new contact row. Rows are only created, and only deleting the profile removes them.
- **The sender is recorded as a recommender** ([Recommenders](#recommenders)) of each new recommendation,
  and of the recommendation or library show a duplicate matched.
- **A poster address is kept only if it is a TMDB image** or the server's image proxy for one
  (`src/lib/posterUrl.ts`, Flutter's `ShowPayloadHelper.readPosterUrl`). The sender chooses the address,
  and every device of the recipient's would load it, including one on the household network. Both clients
  check again when rendering, which covers rows written by any other path.

#### Household sends

A household send is a share code the server delivers. It carries its shows as they were when sent, not
references to the sender's shows, because a private sender's shows are not on the server and a show the
sender deletes afterwards should still arrive.

- **Accepting** imports with the share-code rules, with the sender in the friend's place. The recommender
  is the friend when the sender is one, and the sender's profile name otherwise. The inbox marks the
  shows an accept would skip, by the same rule.
- **Accept and decline delete the send**, accept in one transaction with its import. The inbox therefore
  holds only waiting sends, and a page still listing one handled elsewhere finds it gone rather than
  handling it twice.
- **Both need the server**, because the outcome is decided there and the user needs to know it now.
  Neither client queues them. Offline, both list the sends last loaded with the actions disabled.

#### Household sends for private profiles

A private profile keeps its data on its device, but it can send to the household and be sent to. On every
sync its device registers its identity (name, picture and the device's name) and whether it uses the
household source list, with the server it has settled
([Cross-system backup warnings](#cross-system-backup-warnings)).

- **Registrations have their own table** (`private_profiles`), not `profiles`, so nothing that reads the
  profile list takes one for a household profile, and sync refuses a private profile's own log. Recipients
  come from `GET /api/share/recipients`, which lists both kinds and marks the private ones.
- **A private profile accepts on its device**, where its lists are. The device marks the inbox, imports
  the send, and then reports it received, which deletes it. If that report is lost the send is listed
  again, and accepting it again adds nothing, because everything in it is now a duplicate.
- **Sync with server** replaces the registration with a household profile in one transaction and keeps
  the sends waiting to or from it. The request carries the profile's use of the household list, or the
  profile would leave the list without the user saying so. If the list has gone meanwhile, nothing is
  added and the device asks about its copy first.
- **Deleting the profile on its device** removes the registration and its waiting sends, unless another
  device's copy of the profile still uses the household list. This is best effort. A registration left by
  a device wiped or gone is listed under the web's profile picker with Remove, and a device that still
  has the profile registers it again on its next sync.

#### Avoiding repeat sends

The aim is narrow: do not send someone a share that holds nothing new for them. The receiving side skips
duplicates anyway, so a repeat costs attention, not bad data. Repeats are therefore only warned about or
filtered, and no fuller history (per-show badges, sent-versus-accepted status) is kept. The two paths
differ because the server knows a household member's lists and nothing about a friend's.

**Household.** The server leaves out of each send the shows its recipient already has: in their library
(archived included), in their recommendations, or in a send still waiting in their inbox
(`recipientHasShow` in `server/services/householdShare.ts`).

- As recipients are picked, both clients mark those shows ("Alice has this") by the same rule, without
  hiding any.
- A recipient left with nothing gets no send. Both clients say who was skipped, and keep the sheet open
  when nothing went to anyone.
- The check sees only what has synced. Accept catches the rest: a recipient's offline changes, a private
  profile's lists, or a show added since the send.
- A sender therefore learns which of the shows they are sending are on another member's lists. That is
  limited to the household and to those shows.

**Friends.** A share code is text the user forwards, so the app cannot see who receives it. An optional
Tag Friends step after the shows are picked says who it is for; skipping it checks and records nothing.

- The sent record (`sent_recommendations`) has a row per show, per tagged friend, per send. It holds the
  friend's profile id and the show's media type, TMDB id and title, rather than the contact row or show
  id, which can be deleted.
- Each tagged friend who already got some of the picked shows gets one line ("2 of 5 already sent to
  Alice"). When every show is a repeat it is a warning and the button reads Send Anyway, because sending
  again on purpose is sometimes a nudge. `test/fixtures/sent-summary.json` holds both clients to the same
  counts.
- A send is recorded when the user copies or shares the message, once per code, because a code that is
  never copied went nowhere.
- The record is only as accurate as the tagging, which is accepted: it is a reminder, not proof.

Received and sent rows sync alike: created only, ignored when the id is already there, seeded from the
snapshot and never pruned. A full backup carries both; a profile backup carries neither.

#### Recommenders

Who recommended a show or recommendation is a table of rows (`recommenders`; `src/lib/recommenders.ts`,
Flutter's `recommender_rows.dart`), one per parent and person: the parent's kind and id, the friend's
contact id when the person is a friend, and a name. They are rows rather than a list on the parent so
that two devices adding different people both keep theirs. A row is created or deleted, never edited.

- **A row's id is derived** from its parent plus the friend's contact id, or the name ignoring case and
  surrounding spaces. Two devices adding the same person make the same row. Changing whom a row links to
  therefore replaces it. `test/fixtures/recommender-ids.json` holds the server and Flutter to the same
  ids.
- **Rows follow their parent and friend** through SQLite triggers on the server
  (`createRecommenderTriggers` in `database-migrations.ts`) and on each device. Deleting the parent
  deletes its rows, deleting a friend keeps the name as text, and renaming a friend renames their rows.
  Every database applies the same triggers, so none of this is synced. A migration that rebuilds one of
  those tables drops its triggers and must recreate them.
- **A row is never stored without its parent**, because nothing would remove it. The server refuses such
  a create, a device ignores such a row, and a refusal is dropped without a message, because the parent's
  own delete or collision says what happened.
- **A link to someone who is not one of the profile's friends is stored as the name alone.** When rows are
  queued again with their parent, they therefore go after the friends they link to.
- **A reload removes a device's rows the server lacks**, except those with a create still queued and those
  whose parent the server lacks too: that parent is on the device only because it has a change queued or
  held, and keeping it brings its rows back.
- **The web saves a parent's whole list**, and the server works out which rows to add and remove, so a
  save queued offline still means "these people" when it is replayed.

#### The "Recommended by" field

One shared component in each client (`RecommendedByField`) sets recommenders in Add Title, Add
Recommendation and the Notes dialog. Accepting a recommendation carries its recommenders and notes to the
new show, and Undo puts both back. Friends often share a first name ("Dave"), which shapes the field:

- **A name is never guessed into a friend.** Typing lists every friend whose name matches, and "Use … as
  text"; an entry links only when the user picks a friend. Where a name arrives without anyone choosing
  (Import as Recommendations), it links only when exactly one friend has it (`matchFriendByName`).
- **Every mistake can be undone from the entry.** A text entry offers "Link to a friend…" and "Add as
  friend" (a name-only friend, which needs no share code and works offline). A linked entry offers "Unlink
  from friend". Removing an entry never touches the friend.
- **Adding a friend whose name is text on other shows offers those shows**, from the field or from Friend
  Network: "Is this Dave?" with each show ticked. Linking all of them is the usual answer, and the list is
  there for the other Dave. It also relinks a friend deleted and added again.

#### Reviews

A show's review is a rating, a "Suggest to others" flag and notes, set in the Notes dialog (web
`ArchiveModal`, Flutter `show_dialogs.dart`). A share carries none of it: the review is the sender's own
judgement, and the friend receives only the show.

- **The rating is out of 3**: 1 not for me, 2 OK, 3 liked it, and 0 or null for unrated. Five would be
  too many to choose between. The server refuses any other value from every entry point, so no client can
  store a rating the UI cannot show. Tapping the current rating's star clears it.
- **"Suggest to others" is separate from the rating**, because liking a show and wanting to pass it on are
  different judgements. The Share sheet's "Suggestions only" switch lists only these shows. It is offered
  when the picker lists the whole library and some show is marked, so it never empties the picker, and it
  starts on. The [page filter](shows.md#page-filter) reads the same fields.
- **The card action reads Notes and saving needs no rating**, because the dialog is also where notes and a
  recommender go on a show still being watched. It opens from the Library card, the Watch Now card (_Show
  card actions_ in [ui-patterns.md](ui-patterns.md)) and Archive.

#### Backups made on a device

Flutter builds `mytv-backup-all` and `mytv-backup-shows` from its local database
(`backup/backup_export.dart`), so a profile can be backed up offline, or when no server has ever seen it.
The file has the server's format field for field, with the same integrity hash.
`test/fixtures/backup-export.json` holds both sides to it: a column added on the server fails the test
until the device export carries it. Import ignores the two differences: `schemaVersion` is the device's
own, and `instanceId`, `serverName` and `mdnsName` are null for a device that is not connected.

A full backup needs every profile, so Flutter downloads it from the server.

#### Restoring on a device

Flutter checks a backup as the server does and restores it by the same rules
(`backup/backup_import.dart`), held to the same results by `test/fixtures/backup-merge.json` and
`test/fixtures/backup-recommendations.json`.

- **Merge and Import as Recommendations** run on the device. Each change is a local edit queued for sync,
  so it reaches the server and, from there, other devices.
- **Replace** runs on the device only for a profile the server does not have. It then merges into the
  household source list rather than replacing it, so a profile kept on one device does not clear the list
  for everyone. For a profile on the server, the server does the Replace and the device reloads.
- **A full backup** restores only from the web app.

#### Backup import — settings and source merge rules

A profile import offers three strategies (`POST /api/import` in `server/routes/dataIO.ts`).

**Merge** fills in what is missing without disturbing what is there. Merging the same backup twice adds
nothing.

| Row | Matches by | On a match |
| --- | --- | --- |
| Show | TMDB title: media type and TMDB id | A newer backup row takes over progress, status and review |
| Recommendation | TMDB title | The profile's row stays |
| Show or recommendation with no TMDB id | Row id and media type, even if since [found on TMDB](shows.md#find-on-tmdb); then title, among those of its media type that also have no TMDB id | As above |
| Friend | Row id, so one renamed since is not added again; then name | The profile's row stays |
| Episode mark | Show and episode | The newest edit wins |
| Source | Name | The profile's row stays, `suspendedAt` included, because the live system has the more current information |

Titles and names are compared ignoring case and surrounding spaces. The profile's name,
picture and Search for Matches stay as they are.

**Replace** makes the backup the truth for what it carries and changes nothing else. A shows-only backup
replaces the profile's shows. A complete one also replaces its recommendations, friends, Search for
Matches and each source list it restores, which can be the household list other profiles share. Devices
learn of it through sync generations (_Restores and wipes reach devices_ in [sync.md](sync.md)).

A Replace also restores the profile's name and picture, but only from a backup of that same profile, so
another profile's backup does not rename it.

**Import as Recommendations** (`recommendations`) touches only recommendations. Each backup show with a
TMDB title that is not in the library becomes a recommendation from the name the user gives. When that
title is already recommended, the name is added to its recommenders.

Two rules hold for both Merge and Replace:

- **The profile keeps its choice of source list.** The backup's own list goes to the profile's own list,
  and its household list to the household's when the profile uses that. A profile using its own list takes
  the backup's household list only when the backup has no own list, as in one from before profiles chose.
- **Links follow the rows they name.** "Same as", "Provided by" and recommender rows point at the ids
  their targets have after the import. A recommender whose parent was left out is dropped. One linked to a
  friend the backup does not carry, as in a shows-only backup, stays linked if the profile still has that
  friend and otherwise becomes the name.

#### Full backup import — multi-profile semantics

A full backup keeps its rows' ids, because rows refer to each other by id. A profile import makes new ones,
because it writes into a single profile. Either strategy runs in one transaction, so a failure partway
changes nothing.

- **Replace** empties every table the backup carries (`FULL_BACKUP_TABLES`) and inserts the backup's rows.
- **Merge** matches profiles by id. One already here keeps its name, picture and settings, and its rows
  merge by the rules above. One that is not here is added whole. A profile deleted and made again under the
  same name has a new id, so it appears twice after a merge, which is accepted to keep the rule simple.
- **A Merge never overwrites a row it did not match.** A show, source, recommendation or friend whose id is
  taken by another row gets a new one. No restore uses `INSERT OR REPLACE` (`server/rowInserts.ts` does not
  offer it), so an id this misses fails the restore instead.
- **Profiles from the backup keep their Household Sources and Search for Matches.** Either strategy then
  deletes the household list if no profile uses it.

A backup from before profiles chose those two settings has them on the old account. Its format upgrade
moves them onto each profile (`BACKUP_FORMAT_UPGRADES` in `server/backupFormat.ts`).

### Cross-system backup warnings

Every backup payload carries an `instanceId` — the per-database GUID stored in the `instance` table. A backup's GUID is never copied into a server, so two systems never share one. A profile import, by any strategy and from either client, leaves the server's GUID alone: one profile does not decide the server's identity, and devices learn of a profile restore through sync generations. A full backup's Replace from another system (a different GUID in the backup) gives the server a new GUID, because it now holds that system's data and is no longer the server its devices knew; a full Replace from the same system, a full Merge, and a backup without a GUID keep it. The mDNS announcement is republished with the new GUID (`refreshMdnsAnnouncement` in `server/mdns.ts`), because Bonjour sends the records it was given at publish time. The DataManager compares a full backup's GUID with the server's before opening the import-strategy modal and, when they differ, shows both and says what Replace will do.

A Flutter device that finds a different GUID at its saved address, at startup, on a manual connect or on
any request, does not switch on its own. It stays offline and asks whether to switch
(`SyncResetPrompt.serverChanged`). Picking a server from discovery asks the same way. Nothing reaches the
new server before the user agrees, because one request could decide the switch for them: the new server
answers "profile not found" for the active profile, and that makes the profile private on the device. Two
checks ensure it:

- **The device settles which server it reached before sending anything.** Every request needs a
  `ServerClient`, and only `ServerConnectionService` makes one, after `/api/config` shows the server this
  device knows. A new request path therefore cannot skip the check. The answer is kept until the server
  proves unreachable, refuses a request as below, or the app returns to the foreground, when the device
  may be on another network or the server may have been replaced.
- **The server refuses a request meant for another server.** A full Replace changes a server's id while
  its devices stay connected, and asking again before each request would leave a gap a Replace can fall
  into. So each request names the id it is meant for in `x-mytv-instance-id`, and the server answers a
  mismatch with 409 before any route runs (`refuseOtherServer` in `server/instance.ts`). The device then
  asks the switch question. A request without the header is served: the web app sends none, because it
  comes from the server it talks to. This identifies the server, not the device calling, which would be
  authentication ([Trust Model](#trust-model)).

Switching remembers the new server. What happens to the profiles this device used with the old one
depends on whether the new one lists them:

- **Not listed**: the profile becomes device-only, as described in [sync.md](sync.md).
- **Listed, but never synced there by this device**: the next sync asks the reset question (reload, or
  keep this device's copy), because this device's copy came from elsewhere.

Backups also carry the exporting server's `serverName` and `mdnsName` (`server/instance.ts`), so the mismatch warning can say where a backup came from. They are labels for people, not identity.

Every export carries an `integrityHash`: SHA-256 of the backup's canonical JSON (keys sorted at every level, array order kept), so any reader that parses and re-serializes the file computes the same value regardless of field order. `POST /api/import` takes `{ backup, strategy, recommenderName }` with the file untouched under `backup`; import options must never be merged into the backup, because the hash covers every field in it. The format check runs first, then the hash check. A backup whose hash is missing or doesn't match is refused before any data changes (tests in `server/tests/backupImport.test.ts`).

The DataManager also adds a two-tap confirm to the most destructive combo (Full backup + Replace strategy) — the first tap turns the Import button red and changes its label; the second tap commits. The existing single-profile and merge flows use the regular one-tap import.

### Build-time constants

`package.json` is the one source of the version and the repository's address. Don't write either in a
component.

- **The web app** gets them as `__APP_*__` constants from `vite.config.ts`, declared in `src/vite-env.d.ts`:
  the version, the build stamp (`git describe`), the repository's address and where the third-party notices
  are served. A new constant is added in both files. One the server reads is also defined for the Electron
  main process, in the same config, and for the packaged server (`vite.server.config.ts`).
- **The server** gives the version and build stamp in its first log line, so a log sent with a problem says
  what was running (`server/buildInfo.ts`). A later line does the same for the Flutter web build.
- **Flutter** reads a generated file, `clients/flutter/lib/src/generated/app_metadata.dart`. Run
  `npm run gen:flutter-metadata` after changing the version or address; `flutterMetadata.test.ts` fails until
  you do. It is committed so that `flutter run` works without an npm step.

**Shared messages**: Messages the server, the web app and Flutter must word the same live in
`shared/messages.json`. The server and web app read it through `src/lib/sharedMessages.ts`, and Flutter reads
a generated copy: run `npm run gen:shared-messages` after editing it, and `shared_messages_test.dart` fails
until you do. Only messages that must match belong there; each client words its own screens.

**Releases**: `npm run release` sets the version and tags the same commit ([RELEASE.md](RELEASE.md)). The two
go together because the version is read at build time, so a tag pushed without the bump builds installers that
disagree with their release name.

### Pull-to-refresh and portal'd modals

React events bubble up the React tree even from a child rendered through a portal, so a touch inside a modal
would reach the `PullToRefresh` wrapper in `App.tsx`. A pull there refreshes the tab by mounting it again,
which would close the modal. `PullToRefresh.tsx` therefore ignores a touch whose target is not inside its own
DOM container. New modals need nothing but the existing `Portal` helper, as long as that check stays.
