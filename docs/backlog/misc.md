# Smaller backlog items

Items too small for their own file, grouped by area. When one grows a plan, a design or open questions
worth writing down, move it to its own file and list it in [README.md](README.md).

## Sync and profiles

### Linking or merging two copies of the same person

A device-local profile and a server profile for the same person (a phone's "Jamie" and the server's
"Jamie") stay separate today; `architecture.md` leaves linking/merging as future work on ids. A merge has
to keep one of the two profile ids, and friends who added the other one need to add the profile again, so
the merge UI should make that choice visible rather than pick silently.

### Devices learn of a deleted profile only through a refused sync

Deleting a profile on the server removes every row keyed by its id (`server/services/profileDeletion.ts`)
but records nothing for sync. A device that has the profile finds out only when its next sync is
refused; Flutter then keeps the profile on the device with its data (`SyncOrchestrator._keepOnDeviceOnly`).
Decide whether devices should learn of it directly.

### A friend kept after a delete elsewhere loses its recommender links on the server

Deleting a friend cuts the links of its recommender rows down to the name, on the server and on each device
that gets the delete. A device that chooses "Keep this" for that friend creates the friend again and still has
its links, but nothing sends them, and a device does not change a row it already has, so the server and the
device differ. Found by reading and not reproduced. Deferred because it takes a rare collision and loses only
the link, not the name.

Two things make it more than sending the rows again, as keeping a show does
(`RecommenderRows.requeueForParent`). The server ignores a create of a row it has. And a row keeps its id when
its friend goes, so linking it back to that friend changes nothing: `relinkRecommenders` and `setRecommenders`
both take a row with the wanted id as already right. Removing the person, saving, and adding them again works.

### One operation that throws fails the whole push

`POST /api/sync/push` applies a device's operations in one transaction (`server/routes/sync.ts`). An
operation that the applier refuses is reported in the response's `errors` and the rest still apply, but one
that throws (a database constraint, say) rolls back the whole push and answers 500. The device then retries
every queued change on each sync and none of them reaches the server. Seen when a development database from
an in-between build refused `cleared` episode marks. The fix is a savepoint per operation, catching an error
into that operation's `errors` entry. Deferred because only a database out of step with its migrations has
caused it so far.

### Flutter sync transport policy controls

Flutter runs opportunistic debounced sync after local mutations, on tab switches while offline and on app
resume, with a fixed retry gap after offline failures and manual sync bypass. The remaining
transport-policy layer is product/platform work: decide whether to expose a "Sync over cellular" setting,
add network-change hooks where the platform allows them without heavy permissions, and surface clearer
user feedback while the server cannot be reached.

### Device/profile/server settings ownership cleanup

The intended long-term model is that profiles are stable identities, not "local" or "server" types. A
profile can exist on one device, multiple devices, the server, or all of those places; device/server
labels describe where copies currently live. Device-owned settings should stay local to the installed app
copy, while server settings should describe shared household behavior. Current examples: **Search
for Matches When Adding Shows** and **Household Sources** are the profile's, the same on every device and
in the web app, and **Local Configuration** owns device name/server connection/TMDB/debug controls.
Future server settings should add a **Manage Devices** utility so the household server can show connected
devices, last-seen/sync information, and which profiles each device has joined.

### Move .env runtime controls into app-managed config surfaces

As native clients become primary, environment-only toggles are no longer sufficient for day-to-day setup.
We need a migration path where server and client runtime settings are represented as versioned app config
models (with sane defaults), editable in-app, and persisted in app-owned storage. `.env` should remain
available as an operator override/bootstrap mechanism, but not the only configuration surface.

Initial split to implement:

1. **Server-owned config** (host-level): port/mDNS/authorization mode/logging and other process knobs
   remain server-scoped, with API exposure for read/update where safe.
2. **Client-owned config** (device-level): server base URL/discovery preference/profile bootstrap/feature
   flags live in the native app database/preferences.
3. **Compatibility layer**: startup reads `.env` + stored config and applies deterministic precedence so
   upgrades are predictable.

## Sources

### Source sets per location

Someone who lives in two places, such as a child with two homes, has different services at each. A
profile could keep several named source sets and pick which one is active, with the active set a profile
property, and the sets could sync to the server like other sources. How this works with household
sources, where a profile uses the shared list instead of its own, is open. Deferred because no one needs
it yet; it came up while ruling out a profile with two home servers
([guest-connections.md](guest-connections.md#one-home-guest-everywhere-else)).

### The service picker does not mark a paused source

A show on a paused source is listed as Suspended, not Watching, and is left off Watch Now, but the
service picker in Add Title and Update Progress (`ServicePicker.tsx`, `service_picker.dart`) lists a
paused source like any other. A show added as watching on one then seems to vanish, with nothing on the
way to say why. A "Paused" tag beside the name, as Where to Watch shows, would. Found when a show added
on a source paused in the household list showed only under All.

## Flutter parity and polish

### Windows dark palette

Flutter's dark mode follows the device (see
[client-differences.md](../client-differences.md#look)). Windows uses Material's dark palette, whose greys
are tinted toward the indigo. If that looks wrong next to Windows 11's neutral greys, add a Windows
palette in `mytv_palette.dart` and pick it in `buildMyTvDarkTheme`.

### Native Android app trusting Caddy's certificate

Android apps ignore user-installed certificates unless the app opts in, so a native Android install
cannot reach the Caddy address even after the phone trusts Caddy's certificate. The fix is a
`network_security_config.xml` in the Android build that trusts user certificates. On iOS a fully
trusted root also covers apps, so a native iOS install needs nothing more. Not scheduled: the native Android app has to be
sideloaded, while the Flutter web build installs from Chrome once the certificate is trusted (tested),
so phones use that. Build it when a native Android install is wanted, for example for
[guest connections](guest-connections.md), which need a native app.

## Shows and library

### Web Add Title adds the first match for a picked suggestion

On the web, picking a search suggestion in Add Title searches its title again (`POST /api/search`) and takes
TMDB's first result, so a show sharing its title with another (a remake, a foreign original) can be added in
place of the one picked. Flutter opens the picked show by its TMDB id. The fix is to fetch the suggestion by
its id, which needs a server route that returns the same show details as `/api/search` for a given TMDB id.
Found during the Flutter Add Title port and left out to keep that work to Flutter.

### Web Undo of Accept leaves the card marked Already in Library

On the web, undoing an Accept deletes the new show with `api.deleteShow` and adds the recommendation
back (`RecList.tsx`), but nothing refetches the library, so the restored card still says "Already in Library" and hides Accept until the page reloads. Deleting the show through the shows context, rather
than the API directly, would drop it from the list the card checks.

### A second copy of a TMDB title is accepted

A profile should hold a TMDB title once, and Add Title and Accept check for it, but the server stores a
second copy whatever path sends it, and two devices adding the same title while offline each send one.
The server combines such copies at its next start (`server/services/duplicateRepair.ts`, keeping the
copy furthest along), so until then both are listed. Refusing the second copy, as a second source of one
name is refused, would also need the device that sent it to move its own edits (progress, rating, notes,
marks) onto the server's copy, which is why it is not done yet. Found when an older device's library
synced with two copies of some shows.

### Skip a special from its card

Skipping is only in Update Progress, so dismissing a special that is Up Next takes a tap on the card's
specials line first ([Episode marks](../architecture.md#episode-marks)). If that proves too much, a Skip on
the card, shown only while a special is Up Next, is the place to add it.

### The Notes dialogs store an empty string for no notes

The web Notes dialog (`ArchiveModal.tsx`) and Flutter's Notes and Archive save (`show_dialogs.dart`)
send `comments` as typed, so saving with an empty box stores `""` rather than null, while Accept and
Add Title store null for no notes. Sending null for
blank notes would make the two mean the same thing everywhere.

## Server, web client and tooling

### Flutter session bootstrap tests fail on a busy machine

Tests in `clients/flutter/test/session_bootstrap_test.dart` that load from a server now and then fail with
the server's answer missing (an empty server id, no profiles). Startup gives the server a real 750 ms
(`_startupNetworkBudget` in `session_bootstrap.dart`), and when the machine is busy, as when the suite runs in
parallel parts, the work misses it and the app falls back to its stored data. Setting the budget to zero
gives the same failures. Resolve it so a real failure there is not taken for this one: let the tests set the
budget, so that only a test about a slow server depends on it. Raising the number would only make the
failure rarer.

### Remove the old fallback font copy from the Flutter web build

`scripts/flutter-stamped.js` copies Roboto to `assets/fonts/fallback/Roboto-Regular.ttf`, where builds
from before the app carried its own fonts expect it, so their Reload to update can reach a build that
skips missing files. Remove it in the week after 2026-12-05, once the household's installs have
updated.

### Away from home without a local DNS server

[SETUP.md](../SETUP.md#using-mytv-away-from-home) covers a household whose DNS server can hold a
`home.arpa` name. Most households have only their ISP's router, which cannot. For them, Tailscale's
own HTTPS address for the server (`https://<server>.<tailnet>.ts.net`, with HTTPS certificates turned
on for the tailnet) needs nothing on the router and no certificate on the phone, because Tailscale's
certificates are publicly trusted. An iPhone installed the app from such an address, but the steps
(how the server is published on the tailnet, and which port) were not written down, and Tailscale has to
be connected whenever the app syncs, at home too. Write it up as a second route in the guide once it has
been set up again from the written steps.

### Show the DNS record in Set Up Another Device

The hardest step of a `home.arpa` setup is adding the name to the household's DNS server. Set Up Another
Device in Settings, beside the QR code, could show the exact record needed and a link to a web search
for the user's router model with terms such as "custom local DNS record", without the app knowing how
any router works.

### Guard the install order on Android

Chrome refuses to register a service worker on a page with a certificate error, so a failed
registration on an HTTPS page could make the certificate panel's link a prominent notice before the
user adds the app to the Home Screen. Safari on an iPhone registered it on such a page (the install
opened offline), so this cannot catch an iPhone, where the cost of the wrong order is the icon, and the
panel's steps worked as written. Worth building only if Android installs made in the wrong order turn
up.

### Name the other Caddy in the "Another Caddy is running" message

When something answers on Caddy's default admin address, `server/bundledCaddy.ts` logs that another
Caddy is running and suggests serving MyTV from it (`--caddyfile`, `RUN_BUNDLED_CADDY=false`). That
advice assumes the other Caddy is the household's own. On a Windows test machine it was a stray Caddy
left running for weeks by another project, which the message gave no way to recognize. Naming the
program that listens on the port (its executable path, which Windows and Linux can both report) would
let the user tell which case it is without looking it up.

### Try the Linux server `.deb` on a Raspberry Pi

The headless server packages ([architecture.md](../architecture.md#headless-linux-server-packages))
install on a Pi running 64-bit Raspberry Pi OS and the service starts. Still to check: it starts at
boot, an upgrade keeps the settings and data and restarts the service (and, from a build before
`--server`, brings the new unit with it), and remove then purge leave `/var/lib/mytv` and the `mytv`
user in place.

### The tarball's first run could create its settings file

The `.deb` creates `/etc/mytv/mytv.env` from `.env.example` when it is installed; the tarball leaves the
user to find the hidden `.env.example` in the unpacked folder and copy it to the data folder, and
without it the server runs on defaults with no TMDB key. Proposed: the `mytv` command copies it to
`.env` in the data folder when there is none (never over one), so the user only adds the key. The
user guide's tarball step 2 would shrink to that.

### The README's sample settings repeat defaults

The README's "Common settings" block sets `TMDB_WATCH_REGION=US`, `MDNS_NAME=mytv` and
`MYTV_SERVER_NAME=MyTV`, labelled optional, which are the defaults. `.env.example` now writes such
lines commented out (`#NAME=value`); the README block could match, so a copy of it does not pin
defaults.

### Database compaction

Neither database is ever compacted. SQLite reuses whole pages freed by deletes for later writes, but the
file never shrinks, and pages left partly empty can only be refilled by rows from the same table. So
after a large delete the file stays at its largest size with loosely packed pages. That matters most on
a small server machine such as a Raspberry Pi and on phones.

- **Vacuum after large deletes in Flutter.** The server already does this (`compactDatabase` in
  `server/db.ts`, after deleting a profile, a Replace restore and Delete All My Data). Flutter's
  `LocalDatabase` should do the same after its own Replace restore and Delete All My Data. The user starts each one and waits for it, so the time `VACUUM` takes to rewrite the file goes
  unnoticed.
- **A startup check as a backstop**, on both. Everyday deletes and pruning free space slowly. At
  startup, compare the free page count (`PRAGMA freelist_count`) with `page_count` and vacuum past a
  threshold. With this little data it may never trigger.

### One slow server check shows the web app as offline

The web app's server check (`checkServerPing` in `src/lib/api.ts`) gives up after 2 seconds and then
reports the server offline, so a server busy for a moment (a Raspberry Pi 3 answering a new device's
first sync, say) flashes the offline banner on other devices until the next check 5 seconds later.
Seen opening Settings, whose data section checks the server. Treat the server as offline after two
missed checks, or when a request fails outright, so a slow answer alone does not. Related:
[a slow TMDB refresh does the same](tmdb-usage.md).

### Server test coverage gaps

Server tests live under `server/tests/` using Node's built-in runner (`npm test`, also run in CI); the
Flutter client has its own suite under `clients/flutter/test/`. Still untested from the May 2026
code-review list:

- `src/lib/utils.ts` — `parseTmdbData` normalization against fixture TMDB blobs.
- `server/updateClause.ts` — `buildUpdateClause` allow-list filtering, including the dropped-keys
  console.warn path.

### AuthContext profiles fallback narrower than before

Pre-code-review, `AuthContext.fetchProfiles` fell back to a private `mytv_profiles_cache` localStorage
entry on **any** failure (timeout, 5xx, parse error). Post-migration, `api.getProfiles()` only falls back
via the shared `mytv_fallback_/api/profiles` cache, which kicks in only when `navigator.onLine === false`
or the server returns a 504. On other server errors the call now throws and AuthContext sets
`profiles = []`. Rare in practice — the household-LAN deployment basically never hits "server reachable
but failing" — but worth knowing if it surfaces. Cleanest fix would be a `cacheOnError: true` option on
`fetchWithAuth` so the broader fallback can be opted into per-call. Surfaced during item #5 of the May
2026 review; deferred as low-priority.

### Distributing through app stores

Releases reach households only from GitHub and the household server. Publishing the Flutter app to the
App Store or Google Play is a possible later path, wanted if installing from the server proves too hard
for a household. It needs application IDs, signing certificates and store listings; a check that the
PolyForm Noncommercial license and third-party notices allow that channel; privacy disclosures covering
local storage, household-server traffic and TMDB; and a plan for updates, rollback, support and data
migration for builds that outlive the release they came from.
