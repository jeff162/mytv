# Architecture Decision Log

This is a concise record of durable product and architecture decisions. It is
not a chronological transcript or a replacement for detailed design documents.
Add an entry only when a future maintainer would otherwise reasonably reopen a
settled question.

## Index

| ADR | Decision |
| --- | --- |
| [ADR-001](#adr-001-flutter-is-the-primary-installed-client-path) | Flutter is the primary installed-client path |
| [ADR-002](#adr-002-flutter-ports-core-behavior-from-the-web-application) | Flutter ports core behavior from the web application |
| [ADR-003](#adr-003-profile-ids-are-identity-names-and-origin-are-metadata) | Profile IDs are identity; names and origin are metadata |
| [ADR-004](#adr-004-a-server-is-optional-but-canonical-for-connected-conflicts) | A server is optional but canonical for connected conflicts |
| [ADR-005](#adr-005-snapshot-and-operation-log-have-separate-responsibilities) | Snapshot and operation log have separate responsibilities |
| [ADR-006](#adr-006-sync-uses-domain-specific-conflict-rules) | Sync uses domain-specific conflict rules |
| [ADR-007](#adr-007-household-sources-are-each-profiles-choice-and-the-shared-list-syncs-as-its-own-log) | Household sources are each profile's choice, and the shared list syncs as its own log |
| [ADR-008](#adr-008-discovery-names-are-not-durable-server-identity) | Discovery names are not durable server identity |
| [ADR-009](#adr-009-opportunistic-sync-not-a-permanent-socket) | Opportunistic sync, not a permanent socket |
| [ADR-010](#adr-010-tests-are-derived-from-user-behavior) | Tests are derived from user behavior |
| [ADR-011](#adr-011-devices-join-without-enrollment) | Devices join without enrollment |
| [ADR-012](#adr-012-source-availability-is-preferred-over-premature-feature-breadth) | Source availability is preferred over premature feature breadth |
| [ADR-013](#adr-013-no-login-mode-mytv-is-household-only) | No login mode; MyTV is household-only |
| [ADR-014](#adr-014-timestamps-are-integer-epoch-milliseconds) | Timestamps are integer epoch milliseconds |
| [ADR-015](#adr-015-backups-have-their-own-format-version) | Backups have their own format version |
| [ADR-016](#adr-016-a-server-restore-reaches-devices-through-generations-not-replayed-changes) | A server restore reaches devices through generations, not replayed changes |
| [ADR-017](#adr-017-a-full-restore-from-another-system-makes-a-new-system) | A full restore from another system makes a new system |
| [ADR-018](#adr-018-a-shows-service-is-suggested-from-the-profiles-sources) | A show's service is suggested from the profile's sources |
| [ADR-019](#adr-019-archiving-records-completed-when-everything-aired-has-been-watched) | Archiving records Completed when everything aired has been watched |
| [ADR-020](#adr-020-on-iphone-the-installed-client-is-flutters-web-build) | On iPhone the installed client is Flutter's web build |
| [ADR-021](#adr-021-a-devices-cursor-not-its-absence-decides-whether-it-can-catch-up) | A device's cursor, not its absence, decides whether it can catch up |
| [ADR-022](#adr-022-a-collision-no-rule-settles-is-held-for-the-user-not-discarded) | A collision no rule settles is held for the user, not discarded |
| [ADR-023](#adr-023-phones-install-the-web-build-desktops-use-the-web-app-a-server-serves-both) | Phones install the web build; desktops use the web app; a server serves both |
| [ADR-024](#adr-024-a-shows-status-is-what-its-user-decided-and-caught-up-is-worked-out) | A show's status is what its user decided, and caught up is worked out |
| [ADR-025](#adr-025-migrations-start-from-a-baseline-at-the-first-public-release) | Migrations start from a baseline at the first public release |
| [ADR-026](#adr-026-the-api-protocol-is-an-exact-match-and-a-request-without-one-is-refused) | The API protocol is an exact match, and a request without one is refused |
| [ADR-027](#adr-027-what-tmdb-says-about-a-title-is-kept-once-apart-from-each-profiles-row) | What TMDB says about a title is kept once, apart from each profile's row |

## ADR-001: Flutter is the primary installed-client path

**Status:** Accepted. Refined by ADR-020 and ADR-023.

Flutter is the installed client on personal devices: its web build, installed from the
server (ADR-020, ADR-023), and native builds for Android, Windows, Linux and, where it can be
installed, iOS. It is the installed-app path because it can own local SQLite storage and run one
local-first model in every install. On desktops the React web app, served by the server,
stays the client, and the Electron desktop app is the server on Windows and Mac (ADR-023).

## ADR-002: Flutter ports core behavior from the web application

**Status:** Accepted

The web/server application is the behavioral reference for show management.
Flutter may use different storage, transport, and platform controls, but it
must not invent separate rules for watch progress, release availability,
archive state, sorting, or familiar workflows. The parity matrix is the
mechanism for making this testable rather than relying on a broad claim of
similarity.

## ADR-003: Profile IDs are identity; names and origin are metadata

**Status:** Accepted

Profiles are one shared conceptual pool. A profile can exist on one device,
many devices, the server, or all of them. Stable profile IDs identify people;
names can duplicate. Device-origin metadata is retained to disambiguate a
chooser, not to establish a separate category of profile. Future profile merge
or recovery must operate on IDs and links, never on name uniqueness.

## ADR-004: A server is optional but canonical for connected conflicts

**Status:** Accepted

Flutter must work offline with local SQLite as its immediate runtime source of
truth. When a profile is connected to a server and concurrent changes
cannot safely both apply, the server's canonical snapshot resolves the conflict.
The client refreshes from it rather than replaying known-stale local operations.

## ADR-005: Snapshot and operation log have separate responsibilities

**Status:** Accepted

The server snapshot onboards new clients and recovers stale ones. The operation
log is only an incremental catch-up stream for existing replicas. Retention may
discard old operations after active devices acknowledge them; new clients must
not depend on retained history to reconstruct a profile.

## ADR-006: Sync uses domain-specific conflict rules

**Status:** Accepted

One universal timestamp or row version cannot express MyTV's intent. Show
progress uses a server-owned concern version and can accept a stale forward
advance; sources version details, availability, and relationships separately;
deletes use tombstones. Generic timestamp comparison remains a compatibility
fallback, not the complete conflict model.

## ADR-007: Household sources are each profile's choice, and the shared list syncs as its own log

**Status:** Accepted. Replaces an account-wide switch with a separate opt-in on
each Flutter device.

Each profile uses either its own source list or the household's, and the
choice is the profile's, the same in the web app and on every device. A new
profile starts on the household list when some profile uses it. Joining
switches the profile to the household list, or starts the household list from
the profile's when nobody uses one. Leaving restores the profile's own list,
which is kept while it shares, or adds the household's sources to it, the
household's version winning for a name both have. The last profile to leave
deletes the household list.

The household list is kept as an internal profile, `__household__`, with its
own sync log, cursor, devices and generation. A device using it syncs it after
the profile, so other profiles' changes to it arrive by pulling, as any other
change does.

A switch for the whole account let one person change every profile's sources,
and turning it off threw away the shared list's edits. A separate opt-in on
each device meant the two apps disagreed about what the switch did, and a
device that had not opted in kept a source list that synced nowhere. Logging
the household list under the profile that made each change meant other
profiles' devices learned of it only from a comparison with the whole list
that every sync made.

The choice is not a device's: a profile's sources should be the same wherever
it is open. Joining or leaving offline works on a Flutter device that holds the
household list, and the server repeats nothing the device has already merged.

Joining once merged the profile's sources into the household list. That let
one profile change the list for everyone using it just by joining, with
services only it had. The household list says what the household has, and a
source that is missing can be added to it. Leaving is where a merge helps: the
profile's own list went unedited while it shared, so adding the household's
sources brings it up to date while keeping the ones only it had.

A private profile can use the household list too. Keeping a profile off the
server is about its own data, and the household list is shared by definition:
someone who keeps their shows on their own device still lives in the house and
uses its services. It cannot start the list, because that copies the
profile's own sources to the server.

## ADR-008: Discovery names are not durable server identity

**Status:** Accepted

`MYTV_SERVER_NAME` is a human-friendly display label and `MDNS_NAME` is a
network route. The server instance ID is the durable identity. A client may use
Bonjour/mDNS discovery to repair a saved route only after verifying the instance
ID, and must not silently move to another server based on a familiar
name or IP address.

## ADR-009: Opportunistic sync, not a permanent socket

**Status:** Accepted

Local mutations queue durable operations and request a short debounced sync.
App resume, tab switches while offline and scheduled tasks use the same path;
after an offline failure, requests wait out a fixed retry gap, while manual
sync ignores it. This provides prompt household-LAN
sync without a permanent connection or location/network permissions. Cellular
policy and network-change triggers remain future additions to this mechanism.

## ADR-010: Tests are derived from user behavior

**Status:** Accepted

Tests should first express a feature or conflict scenario and then test the
smallest appropriate layer. In particular, Flutter parity tests should be
derived from web behavior rather than from an existing Flutter implementation.
The sync scenario catalog supplements focused unit and route tests with
end-to-end expectations.

## ADR-011: Devices join without enrollment

**Status:** Accepted, revisit for internet-facing deployment

Any device that can reach the server can create a profile on it and
sync. The network is the trust boundary (ADR-013).

This replaces an optional shared password (`MYTV_DEVICE_JOIN_PASSWORD`) that a
device had to send to create a profile or sync for the first time. It kept
nothing out: every other route, including all of the web app's, was open to
the same network, so anyone refused could use the web app instead. An approval
step was considered and loses the same way, since anyone on the network could
approve themselves. Making either mean something needs a login, which ADR-013
rejects. The server refuses to start with the old setting, because an operator
who set it expects new devices to be kept out.

## ADR-012: Source availability is preferred over premature feature breadth

**Status:** Accepted

The project is source-available under PolyForm Noncommercial 1.0.0. The root
`LICENSE` and README are authoritative. A packaged App Store or Google Play
release remains possible, but is not assumed by current implementation plans.

## ADR-013: No login mode; MyTV is household-only

**Status:** Accepted, revisit if hosting for people outside one household

The optional Firebase-authenticated mode (`AUTHORIZATION_REQUIRED=true`) was
removed. There are no accounts: every request names only its profile, and the
household network is the trust boundary.

The mode did not provide the isolation it advertised: the web client checked
its own Firebase login and sent the Google user id in a header, but the server
never verified a token, so any client could claim any account. The Flutter
client, the primary installed path (ADR-001), never supported it, and no
deployment used it. Making it real would have meant server-side token
verification tied to Google, for a use case the product does not have.

The single `local` account the mode left behind was removed too, from the
schema, the API and backups, because a value that never varies only made
readers work out that an "account" setting was a server setting. The server
refuses to start with
`AUTHORIZATION_REQUIRED=true`, because an operator who set it expects
per-user protection that no longer exists. If MyTV is ever hosted for
independent users, design server-verified authentication from scratch rather
than restoring this mode.

## ADR-014: Timestamps are integer epoch milliseconds

**Status:** Accepted

Every instant MyTV stores or sends is an integer of UTC epoch milliseconds.
Calendar dates (air dates, `lastAiredDate`) stay `YYYY-MM-DD` text.

Timestamps used to be text in two shapes: SQLite `CURRENT_TIMESTAMP`, which is
UTC with no zone marker, and ISO-8601 from JS and Flutter. JS and Dart read the
zone-less shape as local time, so last-write-wins checks saw every
server-edited row as hours in the future and the server rejected device edits
as stale. Comparing the two shapes as strings was wrong as well.

Strict ISO text in a single format would also have fixed it, but only if every
writer and every incoming sync or backup timestamp were normalized to exactly
that format. Even the ISO values differed in precision (Flutter writes
microseconds, JS milliseconds). An integer has one representation, so there is
nothing to normalize, and comparing and sorting are plain numeric. The cost
that usually argues for text, readability when looking at the raw database, is
of no value here.

## ADR-015: Backups have their own format version

**Status:** Accepted

Every backup carries `backupFormat`, a version of the backup document itself,
separate from the database schema version. Import refuses backups without it,
backups below the oldest supported format, and backups from a newer format.
An older supported format is brought up to date by a small upgrade step on the
JSON for each format bump.

The schema version was the wrong thing to key on. A backup is a document that
import reads field by field, and most migrations (new columns) leave its shape
alone, so most schema bumps mean nothing to it. Each client's database also has
its own schema numbering, so a server schema number means nothing to Flutter,
while a format number can mean the same thing to every client.

The plan this replaces would have restored older backups by rebuilding a
scratch database at the backup's schema, inserting the rows, and running the
migrations. That needs a copy of every old schema, which no longer exists
(`buildBaseSchema` builds only the latest), and it would have sent current
backups through the same detour. The cost of format steps is that a change that
breaks the backup shape is written twice, once as a migration and once as a
step. Such changes are rare, and the step is usually the simpler of the two.

Backups from before format versioning are not restored at all; supporting them
was not worth keeping the old converters. Newer backups are refused because
older code could silently drop or misread fields it doesn't know.

## ADR-016: A server restore reaches devices through generations, not replayed changes

**Status:** Accepted

A restore or wipe on the server (Replace import, Delete All My Data) raises a
generation number for each scope it replaced: the profile, or the household
source list. A device that synced against a different generation has its
queued changes for that scope refused, and asks its user whether to reload from
the server or keep its own copy apart. A device that missed changes the server
has since purged (ADR-021) is asked the same when it has unsynced changes.

Logging every deleted and restored row as a sync operation was the
alternative. It has to cover every table, both source scopes and every restore
route, with nothing to catch the one left out; it sends each device a delete
and a create for every row, because a profile import gives restored rows new
ids; and it still lets stale offline edits through, since a create of a new row
or a progress edit to a row a full restore kept has no tombstone to stop it. A
reload is one fetch of the snapshot devices already read on every sync.

A generation, rather than a reset marker in the sync log, because the log is
purged once active devices acknowledge it, and because the number also tells a
returning device whether the server's data was replaced or the device was only
away. The household list has its own generation so that one person's restore
asks other profiles' devices only about the shared sources, and their show edits
keep syncing.

For the household list, a device reloads without asking when it has no source
changes waiting, and otherwise asks with reload as the only choice. Keeping a
copy of a list that other profiles share would leave it apart from theirs for
good, and a profile that wants its own sources leaves the household list
instead (ADR-007).

Asking rather than reloading automatically, because the device's copy may be
the only good one left when the wrong backup was restored on the server.

The web app's offline queue is checked against the same generations, sent as
headers with each replayed request, but a refused change is dropped and the
user told rather than asked: the web app keeps no copy of its own that could be
kept apart, so the only choices would be to drop the change or apply it to rows
the user never saw.

## ADR-017: A full restore from another system makes a new system

**Status:** Accepted

A full backup's Replace from a different MyTV install gives the server a new
install id. A full Replace from the same install, a full Merge, and every
profile import keep the server's id. A backup's id is never copied.

The server used to take the backup's id, so that later backups looked like
they came from the original. That left two systems able to hold one id, and a
device could not tell the restored server from the one it had synced with: its
sync positions and generations, kept per server id, would carry over to data
they did not describe. After the restore the server holds another system's
data, so a new id is the true statement. Devices that knew the old id treat
the new one as a different server and ask before switching, and the switch
asks about each profile whose copy here came from the old one. A profile used
here that the new server does not have becomes private on the device rather than being
hidden, because the old server it belonged to may no longer exist.

Keeping the server's own id was the other option. Every profile's generation
would change, so devices would still ask, but the restored server would claim
an identity whose history it no longer has.

## ADR-018: A show's service is suggested from the profile's sources

**Status:** Accepted

When a show is added, its service is suggested by matching the show's TMDB
data against the profile's own sources (`suggestServices` in
`src/lib/sourceGraph.ts`, mirrored in Flutter's `SourceHelper`). TMDB's
current providers and the show's networks are candidates; a candidate matches
a source by name, or an OTA source by its network name, and aliases of one
service count once. A service is picked for the user only when exactly one
source matches. With several, the picker lists them and the user chooses; with
none, TMDB's top provider is shown as a hint and nothing is picked. A TMDB
refresh never changes a show's service.

This replaces network preferences, which remembered the service picked for a
TV network and suggested it for the next show from that network. They were
added before sources could be mapped (aliases, carried channels, OTA network
names), and the mapping now says the same thing with the user's own
structure: a remembered pick could disagree with it, and lived only on the
server, so Flutter would have needed it synced. The table is dropped and
backups no longer carry it.

Picking TMDB's top provider was the rule before. It ignored the profile's
sources, so it suggested services the user did not have, and saving added
TMDB's spelling as a new source, which is how one service came to have
several sources ("Disney Plus" and "Disney+").

## ADR-019: Archiving records Completed when everything aired has been watched

**Status:** Accepted

Archiving a show records `completed` when every episode that has aired has
been watched, and `archived` (Finished Early) otherwise. A returning series
counts: a show archived with nothing left to watch is still told about its
next season, because only Finished Early shows never surface new episodes.
Announced seasons with no aired episodes do not count against it. An archived
show's badge reads the stored status, so it always matches the group it is
listed under.

The web's archive button and its card badge used to decide differently: the
button compared the position against TMDB's season count, and the badge said
a returning series was never completed. A show could sit under Completed with
an Archived badge, and a show at the start of an announced, unaired season
counted as completed. "Show is over" was the other rule considered: completed
only when TMDB says the show has ended. It treats archiving a returning series
as losing interest, but whether the user had watched everything is the better
signal of that, and Caught Up should not be the only way to keep alerts on a
show taken off the active list.

## ADR-020: On iPhone the installed client is Flutter's web build

**Status:** Accepted. Refines ADR-001. Extended to Android phones by ADR-023.

A native app can be installed on an iPhone only through Apple's paid developer
program, or by re-signing it from a Mac every week, which is too much to ask of
a household. So on iPhone the installed client is Flutter's web build, served
by the server and added to the Home Screen from Safari. It is the
same app as the native builds: it keeps its own SQLite database in the
browser's storage, works with no connection, and syncs with the server the
same way.

The alternative was the React web app as the installed PWA, with a database in
the browser. That meant porting Flutter's local rules, sync and share-code
handling to TypeScript, leaving two implementations of the same rules to keep
in step, and until then the web app's replay of saved requests, which cannot
see conflicts or results the server works out. The web build gets all of that
from the code Flutter already has.

What is accepted with it:

- **It draws its own screen.** Flutter renders to a canvas rather than using
  the browser's controls, so scrolling and text input feel less native than
  Safari's, and each screen is slow the first time it opens.
- **It needs the server's HTTPS address.** Browsers run the service
  worker that lets an installed app open offline only on a secure page, so a
  household serves it over HTTPS (see `docs/SETUP.md`). It must
  be served from the same address as the server's `/api`, which sends no
  cross-origin headers.
- **The browser sets the limits.** It cannot look for servers on the network
  (it does not need to: the address it was loaded from is its server), read
  the device's name, or save files except through the share sheet or a
  download. iOS keeps a Home Screen app's storage apart from Safari's, so
  installing it makes a new device. The browser may clear that storage when
  the device runs low on space unless it grants persistent storage, which the
  app asks for. A profile that syncs loses nothing it cannot load again, so
  the app warns only on a device whose storage the browser may clear and whose
  profile has no copy on the server.

The React app stays the browser UI and the behavioral reference (ADR-002).
Household features need the server in every client.

## ADR-021: A device's cursor, not its absence, decides whether it can catch up

**Status:** Accepted

The server purges a profile's sync log up to the oldest cursor among its
devices and records how far it purged. A device whose cursor is older than
that point missed changes that are gone: its pull is answered with a snapshot
refresh, and its push, which carries its cursor, is refused whole. With
unsynced changes it asks its user to reload or keep its copy (ADR-016).

The rule it replaces judged a device by how long ago it was last seen
(`MYTV_SYNC_DEVICE_ACTIVE_DAYS`). That window still decides how long an absent
device holds back the purge, and when the server forgets it. But absence only
approximates what matters: a device away a long time loses nothing if the log
still holds what it missed, and the server could not forget a device's record,
because a returning device without a record looked new and its stale queue
went through. With the cursor on every push, a forgotten device needs no
special case: it stopped holding the purge back when it was forgotten, so its
cursor is older than the purge point.

The purge point is stored rather than read from the log, because purging
usually empties the log, and an empty log hid every gap.

## ADR-022: A collision no rule settles is held for the user, not discarded

**Status:** Accepted

Where a device's queued change meets a change from elsewhere, a rule settles it
if one gives the obvious answer: the farther watch position wins, and for
fields without a version the newest edit of each field wins. Otherwise (a
source's details, availability or links changed in both places; an edit on one
side against a delete on the other) the server refuses the change and answers
with its own row, and the device holds the change with that row until the user
picks one. Everything else keeps syncing meanwhile.

Dropping the refused change into a report was the alternative. The user rarely
opened the report, so a rename or an edit to a show deleted elsewhere vanished
without the user ever seeing both versions. No rule can pick between two names
or between keeping and deleting a show; only the user knows.

Only the server decides what collides. A device could compare its changes with
the server's rows before sending, but another device can push in between, so the
server has to check anyway, and two copies of the rules have to match. Held
changes are sent again on every sync for the same reason: the server's answer
is what says a collision has gone.

## ADR-023: Phones install the web build; desktops use the web app; a server serves both

**Status:** Accepted. Refines ADR-001 and ADR-020.

- **Personal devices install Flutter's web build.** iPhones and Android phones add it to the Home
  Screen from the server's HTTPS address. For most people adding a web app from the browser
  is easier than sideloading a native app, and on iPhone it is the only practical way (ADR-020). Native
  Flutter builds stay as an option where they can be installed (Android, Windows, Linux).
- **Desktops use the React web app** in a browser, served by the server. It is a long-lived
  client, not only the behavioral reference.
- **The server is what a household installs.** Phones need one to install the web build
  from, and it is optionally their sync and backup partner. On Windows and Mac it is the Electron
  desktop app, which Linux desktops can use too. Linux servers and Raspberry Pis want a headless
  package instead (`docs/architecture.md` → "Headless Linux server packages"), because Electron needs
  a desktop session.
- **Caddy is part of the setup, not an extra.** An installed web app opens offline only from an HTTPS
  address, and Caddy on the server machine provides it. The desktop app bundles Caddy
  (`docs/backlog/laptop-provisioning.md`), and the app helps each device install Caddy's certificate
  (`docs/SETUP.md` → "Set Up Phones and Tablets").
- **Three clients, one set of rules.** The React app, the Flutter web build and native Flutter follow
  the same show-management rules (ADR-002). A client may differ where its platform calls for it, and
  each difference is listed in `docs/client-differences.md`, so it is a choice
  rather than drift.

The alternative was native Flutter as the installed app everywhere. That needs Apple's paid developer
program on iPhone (ADR-020) and sideloading on Android, which is too much to ask of a household, and it
would have left the React app as a client on its way out while desktops had no better one.

## ADR-024: A show's status is what its user decided, and caught up is worked out

**Status:** Accepted. Refines ADR-019.

Status used to mix two things: what the user had decided (watching, archived)
and where they stood (caught up). Nothing said "interested, not started", so
every added show was one being watched, and a caught-up show had to be asked
about again for each new episode, or dropped from view once it had two.

Want to Watch is a stored status because it cannot be worked out: "added but
never watched" does not describe a show put aside partway. Caught up is not
stored, because it follows from the position and what has aired, and a stored
copy goes stale by itself the day an episode airs. The exception is a show with
nothing known to have aired, where only its user can say.

Turning a source on no longer unarchives shows with something new. It relied on
the stored caught-up status, New Releases lists those shows already, and
archiving is the user's decision to reverse.

## ADR-025: Migrations start from a baseline at the first public release

**Status:** Accepted

When MyTV went public, the migrations were dropped and the latest schema became
the starting point: server schema 47, Flutter's local database 20, and backup
format 11 as the oldest a restore reads. Every database and backup before then
held test data, so the conversions that built up to that schema had nothing
left to convert, and keeping them meant carrying their code, tests and shared
fixtures for good.

A server database older than the baseline is refused at startup rather than
reset, because it may be the only copy of a household's data and its operator
can move it aside. A device database older than its baseline starts again
empty, because a phone has no operator to act on a refusal and a device that
can't open its database can't run.

From here on a schema change is a migration: real households hold data worth
converting, and nothing drops and recreates a table to avoid writing one. A
later reset needs the same condition, no database left that predates it.

## ADR-026: The API protocol is an exact match, and a request without one is refused

**Status:** Accepted

Every request names the API protocol version it speaks, and the server refuses
any other version, or none. The client then says which side needs updating:
reload or update the client when the server is newer, update the server when
it is older.

A newer client meeting an older server is unusual, since it means a server was
restored from an older copy or an older release was installed, but it costs
nothing to handle once the version is on every request. Accepting a range of
versions would mean code on both sides that reads old shapes, kept for as long
as an old copy might still be running. An exact match keeps one shape in the
code: when the version goes up, each side converts what it stores, and an
out-of-date copy stops syncing with a clear message instead of reading data
wrong.

A missing header is refused rather than treated as the current version, so a
client from before the protocol existed is told to update instead of writing
rows in shapes the server no longer expects. `/api/config`, the image proxy and
the Caddy root certificate answer any version, so a client can learn what it's
talking to.

## ADR-027: What TMDB says about a title is kept once, apart from each profile's row

**Status:** Accepted.

A show or movie's TMDB details are one `titles` row, keyed by media type and
TMDB id. A profile's show or recommendation holds only what is that profile's
own and names its title by those two.

Each profile's row used to carry a full copy, so a title several profiles had
was stored and refreshed once for each, and a refresh for one left the others'
copies old.

- Recommendations use the same rows but keep their own table, because one is not
  on the user's list until it is accepted.
- A title entered by hand has no `titles` row. Two people's "The Office" may be
  different shows, so there is nothing to share it by.
- Seasons and episodes stay inside the stored details, because nothing queries
  across episodes.
- Details are not edits. They log no operation, change no `updatedAt`, and are
  never reported as losing to a newer edit. They sync on their own, and the
  newest fetch wins (`fetchedAt`), because details inside every show were nearly
  all of what a sync transferred and did not say how old they were.
- `fetchedAt` is apart from `updatedAt`, which decides whose edit wins, so a
  refresh that moved that would look like an edit.
- The server does not refresh on a schedule of its own, because it would fetch
  for profiles nobody opens. Two devices opened at once may both fetch a title,
  which is harmless.
- A movie's `availableSince` stays on the show, because it depends on the
  profile's sources.
