# Local-First Sync Model

How the Flutter app's copies of a profile and the server's stay in step: the rules and the reasons for
them. For a short version, see [PROJECT_OVERVIEW.md](PROJECT_OVERVIEW.md#sync-design); for end-to-end
cases, see [sync-scenarios.md](sync-scenarios.md); for the rest of the system, see
[architecture.md](architecture.md).

Sync is between the Flutter app's copies of a profile, one on each device, and the server's. Each
device's copy can be changed offline and is reconciled when the server can be reached. Any device on the
network can sync, because the network is the trust boundary ([Trust Model](architecture.md#trust-model)).

The web app takes no part: it keeps no copy of the library, and reads and writes through the server's
REST routes. Its offline queue replays those HTTP requests, which the server judges by the same rules
through headers (_Offline Sync & Request Queuing_ in
[architecture.md](architecture.md#progressive-web-app-pwa--offline-availability)).

In the Flutter app, sync lives in `clients/flutter/lib/src/sync/`: `SyncOrchestrator` runs each sync,
`LocalSyncService` sends the queue and applies what comes back, and `SyncClient` calls `/api/sync/*`. On
the server it is `server/routes/sync.ts`, with the rules for each kind of change in
`server/services/syncApplier.ts`.

## Terms

- **Profile**: A person or viewer in the household. Shows, recommendations, contacts and settings belong
  to a profile.
- **Device**: An installation of the Flutter app, with a stable `deviceId`. A profile can be on many
  devices, and a device can hold several profiles.
- **Operation**: One change a user made, as it is queued on the device, sent, and logged on the server.
  Its `operationId` makes sending it twice harmless.
- **Operation log**: The server's record of recent operations (`sync_operations`), which devices pull to
  learn what changed since they last synced.
- **Cursor**: How far into the log a device has applied changes.
- **Snapshot**: The server's current rows for a profile, with the cursor they match.

## Finding the server

The server announces itself in two independent ways, so a problem with one can't stop the other
(`server/mdns.ts`):

- **A hostname**, `MDNS_NAME.local`. It must be unique on the network, since two hosts answering for one
  name is a real conflict.
- **A MyTV service** (`_mytv._tcp.local`), carrying the server's `instanceId` and its display name,
  `MYTV_SERVER_NAME`. The display name need not be unique: on a clash the service is announced as `Name
  (2)`, while devices still show the configured name.

The server answers a hostname query with its address on the asking device's subnet, or not at all when it
has none there (`server/lanAddress.ts`). It answers Android's resolver by unicast as well, because that
resolver does not hear the multicast answer (`server/mdnsHostname.ts`).

Devices show the display name but identify a server by its `instanceId`. When the saved address does not
work, a native build looks for a server with the same `instanceId` and uses the address it finds. A
device never switches to a different `instanceId` without asking ([Cross-system backup
warnings](architecture.md#cross-system-backup-warnings)).

## Profiles on a device

### Profile names are labels

The stable profile `id` is the identity. Duplicate names are allowed, because devices can each create a
"Guest" while offline. A profile records who it belongs to, and choosers show the device's name beside a
profile that belongs to one, so equal names can be told apart. Linking or merging two profiles is not
built; it would have to work on ids, not on names.

### A device holds its own profiles, not the household's

The Flutter app's chooser lists the server profiles added to this device and the profiles only on it, so
switching profiles is switching between the people who use the device.

- **Adding.** First run and Add Profile offer the server's profiles beside creating a new one. Without a
  server, Add Profile goes straight to creating one. Making a profile active is what adds it. Choosing a
  server profile never merges it with one already on the device: both stay, each under its id.
- **Removing** deletes everything the device holds for the profile.
  - A profile only on this device is gone, and a private one's registration is removed from the server.
  - A server profile stays on the server and its other devices, and can be added back. Its unsent changes
    are sent first when the server can be reached, and dropped when it cannot, since removing is what the
    user asked for.
  - No sync runs meanwhile, or it could write the profile's rows back
    (`OpportunisticSyncService.runExclusive`).
  - Removing the active profile leaves none active, so the device asks who is watching.
- **Deleting a profile from the server** stays in the web app
  ([profiles.md](backlog/profiles.md#questions-to-settle)).

### Private and waiting profiles

A profile on one device alone is either private or waiting to join the server. The user chooses in the
profile's editor.

- **Private** (Local to device in the editor, Device only in the chooser). Its data stays on the device,
  because connecting to a server is not consent to publish a profile kept on one device. Only its
  identity reaches the server, so household sends work (_Household sends for private profiles_ under
  [Sharing & Import Bundles](architecture.md#sharing--import-bundles)). It can use the household source
  list, the only log it syncs.
- **Waiting** (Sync with server, chosen while the server cannot be reached). It joins by itself on the
  next sync that reaches the server this device last synced with, whether or not it is the active
  profile. A server that can't be reached, or fails, leaves it waiting. A refusal would only repeat, so
  it makes the profile private and the user is told.

A profile is private rather than waiting when it is created with no server set up, and when the device
keeps one the server no longer has (below).

The server refuses to sync a profile it has no row for, so a client that skips the check still cannot
store data under an id no profile list shows.

### Adding a profile to the server

Adding a profile made on a device is one request, `POST /api/sync/profiles`. In one transaction the
server creates the profile under the same id, applies everything queued for it, and registers the device
with its cursor past those changes. Nobody sees a half-built profile, and a failed add leaves the profile
on the device with its queue intact.

The name, picture and settings go as the device has them now. Changing one while the profile is only on
the device therefore drops any older change to it still queued, which would otherwise undo it.

Repeating the request after a lost response is safe. When the server already has the profile, from that
first try or from a second device adding a profile both kept, the device's cursor stays where it was, so
its next sync pulls what other devices changed meanwhile, deletes included.

### When the server no longer has a profile

A device can find that a profile it has used is gone from the server's list, or have a sync refused
because of it. What it does depends on why:

- **Deleted.** The device keeps the profile as a private one, with its data, because the deletion may
  have been a mistake on another device. It is private so that it is not published again on its own,
  which would undo a deliberate deletion.
- **Taken local by another device** (below). The device drops its copy and its unsent changes, because
  the profile is the other device's now. It says nothing, unless the profile was this device's until the
  web app gave it away. The server says which device took it (`takenLocalBy`). A registration that names
  no device is not enough to drop a copy, because the first device to notice a deletion registers the
  profile it keeps under the same id. A device's record of the owner does not decide this either, because
  it can be out of date.
- **The device switched to a server that does not list it.** The device keeps it as a private profile,
  because the old server may be gone and hiding the profile would leave its data with no way to reach it.
  Moving back to the old server reattaches it.

A kept profile's sources, shows, recommendations and contacts are queued again
(`requeueProfileForUpload`). Their earlier changes were already sent and cleared, so without this, adding
the profile back would leave it empty on the server.

### Who a profile belongs to

A server profile belongs to one device or is unowned, and only that device can take it local. A profile
made on a device starts as that device's, and one made in the web app starts unowned.

The web app's profile editor can change it (Belongs to; `server/services/profileOwner.ts`), for a profile
made in the web app for someone who then uses it on their phone, or one whose device was reset or
replaced and came back with a new id. It offers only devices the server has a sync record of for the
profile, so the new owner holds a copy to keep.

Nothing is sent to the devices. Each reads the owner from the profile list the next time it loads it, and
the device that lost the profile tells its user then. Until then it may still take the profile for its
own, so the server checks the owner when a device takes one local.

### Taking a server profile local

The device a server profile belongs to can make it Local to device in its editor while it can reach the
server. Every other device shows the choice locked, with a note saying who the profile belongs to. This
removes the profile from the household's other devices, which is why only its owner may do it. An unowned
profile has no device to keep it.

1. The device syncs the profile, so it holds the other devices' latest changes.
2. The server, in one transaction, deletes the profile's rows and registers it as a private profile,
   recording which device took it (`POST /api/sync/take-local`, `server/services/profileTakeLocal.ts`).
   Household sends waiting to or from it stay.
3. The device makes the profile private and replaces its queue with creates of everything it holds, so
   Sync with server later puts it all back.

A profile that used the household source list goes on using it.

## What syncs

Each kind of data takes only the actions that make sense for it:

| Data | Actions |
| --- | --- |
| Shows, sources, recommendations, contacts | create, update, delete |
| The profile's name, picture and settings | update |
| Recommenders | create, delete |
| Episode marks | create, which also replaces the mark's state |
| Received and sent records | create |

- **Profile edits** wait in the queue like any other, so a device can make them offline, and it shows
  them over the profile list it loads until they are sent. Other devices read a new name or picture from
  the profile list. They apply a pulled change to the Household Sources or Search for Matches setting at
  once, since the first decides which source list the profile shows. An edit to a profile other than the
  active one waits until that profile next syncs.
- **Sources** belong to the profile's list, or to the household's while the profile uses that one, which
  has a log of its own (below).
- **TMDB details** sync apart from the log, and the newest copy wins ([TMDB data is stored, not looked
  up](architecture.md#tmdb-data-is-stored-not-looked-up)). Refreshing them is no user's edit, so it
  leaves `updatedAt` and the edit times alone.

Changes the server makes itself, for the web app or in a larger workflow such as accepting a
recommendation, are logged as operations of the `__server__` device, so Flutter devices learn of them.
Each is logged in the same transaction as the change, so a failure between the two cannot leave a change
devices never learn of.

## How a sync runs

### When a sync runs

Changes are saved to the device's database first and synced soon after. A change and the operation that
sends it are stored in one `LocalDatabase.transaction`, because a device killed between the two would
keep a create that never syncs, or a deleted row that comes back on the next pull. Only `LocalDatabase`
methods join that transaction, so a new kind of change adds its writes there.

A sync is requested by:

- a change on the device, after a short debounce that is shorter for the first Watched tap;
- switching tabs while offline;
- the app starting or coming back to the foreground;
- a screen load that finds the server reachable when the last one did not. This syncs even with nothing
  queued, so the connected dot does not go green while changes wait, and because the server may have
  changes for the device.

After an attempt fails because the server cannot be reached, requests wait out a fixed gap
(`OpportunisticSyncService.offlineRetryGap`) and make one attempt when it ends. The gap is fixed because
every attempt comes from something the user did; a growing one would ignore the user for minutes after
the server came back. A manual sync or a pull to refresh ignores it. Nothing retries on a timer, and
nothing runs while the app is closed.

Anything that finds the server unreachable reloads the screen in offline mode, so the connected dot and
the household inbox switch together. A background sync that fails for another reason says "Sync failed"
once, until a sync succeeds, and its changes stay queued. A pull to refresh that fails so says it each time.

This keeps devices close to real time without a WebSocket or location and Wi-Fi permissions.

### Pull, then push

A sync first compares generations (_Restores and wipes reach devices_, below), and then:

1. **Pulls** the server's changes. A pulled change skips a row that has a change queued on the device, so
   the device keeps showing its edit until the edit is sent or settled.
2. **Pushes** every queued change. The server stores and applies each one, and answers those it does not
   take.
3. **Refreshes** from the server's rows (the snapshot), and acknowledges its cursor.

Most changes that meet a change from elsewhere are settled by rule on the server (_Conflict rules_,
below). The rest are **collisions** the user decides, because no rule can pick between two names, or
between keeping and deleting a row:

- a source's details, availability or links changed both here and elsewhere;
- an update to a row that is gone;
- a delete of a row edited elsewhere since.

Only the server judges them (`COLLISION_REASONS` in `server/routes/sync.ts`), because another device can
push between a check made on this device and its push. It returns each in the push response's `conflicts`
with its current row, or null when the row is gone. The device holds the change in its queue with that
row and sends it again on each sync, so it goes through once nothing collides. A change to a row gone
from the device too needs no choice and is dropped.

A change that was already made elsewhere is applied as done, not refused. Two suspensions count as the
same change whenever each began, and the server keeps the date it has.

### Joining, and refreshing from the snapshot

`GET /api/sync/snapshot` returns a profile's current rows with the cursor and generations they match,
read in one transaction. It is the source of truth. The log cannot fill a new device, because it is
purged and does not go back to the profile's start.

**Joining.** A device joins a server profile it has never synced and holds nothing for. It stores the
snapshot and its titles in one transaction and only then makes the profile active, so a joined profile is
either whole or absent. A profile the device already holds, such as one it moved back to this server
with, syncs as usual, so nothing it holds is overwritten.

**Refreshing.** The refresh that ends each sync adds and updates rows, and leaves rows with a queued
change alone. It removes rows the server lacks only when the device missed changes (the gap rule) or the
user chose to reload. A show without a queued change always takes the server's row, even if the device's
timestamp is newer.

Cursors are kept per server and profile, because one shared by several profiles would skip changes after
switching.

## The operation log

### Devices and cursors

A device is registered in `sync_devices` the first time the server hears of it, with a cursor of 0. It
sends its name as it syncs, and a rename also renames the owner of the profiles that belong to it.

A device acknowledges its cursor (`PATCH /api/sync/devices/:deviceId/cursor`) only after it has applied
the pulled operations and stored the cursor. A pull does not advance it, because returning operations to
a device is not knowing that the device applied them. A pull cannot rewind a registered device either:
the server uses the newer of the cursor it is sent and the one acknowledged.

Pull order is the server-assigned `sequence`. Timestamps and versions decide conflicts, not order.

### Purging

When a device acknowledges its cursor, the server purges the operations every device of the profile has
acknowledged, and records how far it purged in `sync_log_floors`. That point cannot be read from the log,
because purging usually empties it. Tombstones whose delete was purged go too, except those of combined
copies.

Before purging, the server forgets devices it has not heard from for `MYTV_SYNC_DEVICE_ACTIVE_DAYS`, so
an absent device stops holding old operations.

### The gap rule

A device whose cursor is older than the purge point missed changes the server no longer holds.

- **Pull** sets `snapshotRequired`. A device with nothing queued reloads from the snapshot.
- **Push** is refused whole, with nothing stored or applied, because the device's changes were made
  without knowing what it missed. The changes stay queued, and the user chooses between reloading and
  keeping this device's copy, as after a reset.

How long the device was away decides neither answer. A device the server forgot needs no special case,
since the server purges past its cursor or still holds everything it missed.

### The household list's log

The household source list has a log of its own, `__household__`, with its own sequence, devices,
tombstones and purge point. A request names it with `?scope=household` and acts as its profile. A profile
that does not use the household list is refused with a 409 carrying `householdSourcesNotUsed`. This is
the one log a private profile can sync, so none of its other data can reach the server.

A sync runs the household log first and then the profile's, so changes made to the list before leaving it
are sent while the profile still uses it. When a join waits to be sent, the profile's log goes first,
because the server accepts household changes only after the join.

## Conflict rules

MyTV data is personal entertainment state, so a rare imperfect merge is acceptable if the rules are
understandable and easy to recover from. They follow what the data means:

| Data | Rule |
| --- | --- |
| Show, recommendation, contact and profile fields | Newest edit wins, field by field |
| Watched progress | Versioned; a stale edit counts only if it is farther |
| A source's details, availability and links | Versioned; a stale edit is held for the user |
| Episode marks | Newest edit of each mark wins |
| Deletes | Tombstones |

### Newest edit wins field by field

The server applies an incoming field only if its edit is at least as new as that field's last edit
(`sync_field_edits`, `server/services/fieldEdits.ts`). Judging the whole row by its latest change would
let a Watched click on one device drop a rating made earlier on another, though the two touch different
fields.

- Sync push, the web's edit routes and backup Merge all record edit times. A live web edit is the newest
  and applies whole. One replayed from the web's offline queue carries the time it was made and is judged
  like a pushed one.
- A create for a show the profile already has is judged over the fields that differ. It carries the whole
  row with one time, so a field with no recorded edit time is judged against the server row's
  `updatedAt`. A field the device never changed then does not undo a newer change made elsewhere.
- An update that keeps some fields applies those and lists the rest in the push response's `partial`, and
  Flutter names the lost ones in a toast. One that loses every field is refused.
- A row's `updatedAt` never goes back when an older edit wins some fields, because devices take a pulled
  row only when it is at least as new as theirs, and the check for deleting a row edited since reads it.

### An update carries only what the edit changed

The server applies every field it is sent, so a whole row would write the device's copy of fields it did
not touch over newer changes from elsewhere. An edit that changes nothing queues nothing.

Fields that must stay consistent go together. Season and episode are always sent as a pair, or halves
from two devices would combine into a position nobody watched to. A source update sends each changed
group whole.

The web's show dialogs follow the same rule, which matters more there because a live web edit applies
whole. Pulled operations still carry whole rows, because the server logs its row as it is after applying
the change.

### Versioned edits

An edit of a versioned group carries the version its client last knew (`baseVersions`). The server
applies it if that is still the current version, and bumps only that group's version. Only the server
sets versions. The web's edit routes apply the same checks: a refused edit gets a 409 with the server's
copy, and the page refetches and says the change was not saved. An edit with no base version is not
checked this way; for a source, the whole row's `updatedAt` decides instead.

- **Watched progress** (`progressVersion`, `server/showProgress.ts`). A stale edit is refused unless it
  moves the position farther ahead than the server's. Watch Later is refused when the progress has moved
  on since ([Show status](shows.md#show-status)).
- **Sources** (`src/lib/sourceVersions.ts`) have three groups: details (`name`, `type`, `networkName`),
  availability (`isActive`, `suspendedAt`) and relationships (`aliasForSourceId`, `providedBySourceId`).
  A stale edit is a collision, so an old offline rename cannot overwrite a newer one, while a rename and
  a suspend made apart both apply.

Both clients save show edits one at a time, each starting from the latest copy of the show. Otherwise a
second Watched tap that lands before the screen redraws would repeat the first one's edit and be refused
as stale. On the web, Undo for a refused Watched click does nothing, because the position before the
click would wind back the other device's change.

### Source invariants

These hold however a source edit arrives, through `/api/sources` or `/api/sync/push`:

- A source has a name and a type, `streaming` or `ota`.
- Names are unique within a list, ignoring case and surrounding spaces.
- Links stay within the list, never point at the source itself, and never form a loop.

The routes refuse an edit that breaks one with a 400, and sync refuses the operation and does not log it.
A restore does not write a second source of one name, points links to it at the first, and reads an
unknown type as `streaming` rather than refuse the backup. At startup the server combines same-named
sources left from before these checks (`server/services/duplicateRepair.ts`).

When a device's source is refused as a duplicate, the device removes its copy and takes the server's, so
its list also returns to one source per name.

### Deletes

Rows are really deleted, so normal queries stay simple, and each logged delete leaves a `sync_tombstones`
row. A create no newer than the tombstone is refused, which stops an offline device from bringing back a
row another device removed. A newer create may reuse the id and clears the tombstone. Tombstones can be
purged with the log, because the gap rule already stops every device that could still send a stale change
to the row.

### Edits of a combined copy

When the server combines two copies of a title ([Combining
copies](shows.md#combining-copies)), a device or the web's offline queue may still hold edits
of the one removed. Its tombstone names the copy kept (`mergedInto`), and the server applies such edits
there:

- Notes are added rather than replaced.
- A position counts only if it is farther.
- A change of title or TMDB id is dropped, because undoing Find on TMDB must not unmatch the copy kept.
- A delete is dropped, because it removes a copy and not the title.

The operation is logged under the kept row's id, or devices that pull it would list the removed one
again. The snapshot lists the removed ids (`mergedCopies`), so a device drops those rows. These
tombstones last as long as the kept copy, because the web's queue has no cursor for the gap rule to
judge.

### Deciding a held collision

A banner counts the rows with held changes, and the user decides one row at a time, all of its held
changes together (`sync_collision_dialog.dart`).

Three rules keep a held row whole until then:

- Once a change to a row collides, later changes to that row are held with it, because they may build on
  it. The exception is a create of a row that is gone, which carries the whole row and so replaces the
  edits refused before it.
- The refresh leaves the row as this device has it, since that copy is one of the two versions on offer.
- When two edits made here change the same group of a source, the second is based on the version the
  first produces, so they do not collide with each other.

The choices:

- **Keep this** replaces the held changes with one the server will accept, sent on the next sync: an
  update based on the server's versions, a create of the whole row if it was deleted elsewhere, or the
  delete again if this device deleted it. If the row changes elsewhere before that sync, it is held
  again.
- **Use server's version** drops the held changes and takes the server's row, or deletes the row here
  when the server no longer has it. This does not go in the rejected-changes report: the user chose with
  both versions in view, so reporting them as not applied would read as a failure.

Either choice is local, so it works offline. One made after the server already took the change does
nothing.

### Refused changes

Any other refusal comes back in the push response's `errors`. The device drops the change, records it in
the rejected-changes report ("Local changes not applied" in Local Configuration), tells the user why in a
toast, and refreshes from the server's rows. A refused change is not sent again over newer server state.
The report keeps only the latest refusal, so fields lost from an applied update are only toasted, or they
would push a refusal out of it.

- **One bad operation does not stop the rest.** Each is applied in a savepoint, so one that throws is
  refused alone. A failure of the database itself, such as a full disk, fails the whole push instead,
  because a refusal would make the device drop a change that was not at fault.
- **An operation the server does not understand is kept** in the log for clients that do
  (`isKeptForOtherClients`). Every other refusal is removed from it.

## Restores

### Restores and wipes reach devices through sync generations

A Replace import or Delete All My Data rewrites rows directly rather than through operations, so a device
cannot catch up by pulling: it would keep rows the server dropped, and a profile import's new ids would
leave it holding two copies. Instead the server keeps a generation number for each profile and one for
the household source list, and raises it in the transaction that replaces the data
(`server/services/syncGenerations.ts`).

| Event | Raises |
| --- | --- |
| Profile Replace, Delete All My Data | The profile's, and the household list's when it rewrote or cleared that list |
| Full-backup Replace | Every profile's and the household list's |
| A joining profile starts the household list, or the last to leave deletes it | The household list's |
| Merge, Import as Recommendations | Nothing, because the refresh already brings added and updated rows |

Any difference counts, not only a lower number, because a database file restored from an older copy can
leave a device ahead. No backup carries generations, so restoring one cannot bring an old number back.

A device reads the generations before it pulls or pushes, and compares them with the ones it last synced
against. It also sends them with each push, and the server refuses changes made under another generation,
which covers a reset that lands between the read and the push. Refused changes stay queued. A device that
has not synced with this server before takes the server's numbers without asking.

- **The profile's changed.** The sync stops before anything is sent, and the user chooses to reload from
  the server or keep this device's copy, because that copy may be the only good one left if the wrong
  backup was restored. Kept, the profile stops syncing on that device, and a banner and Sync offer the
  reload later.
- **The household list's changed.** With no unsent changes to the list, the device takes the server's
  without asking. Otherwise it asks, with reload as the only choice, because a kept copy of a shared list
  would stay different from everyone else's for good. The household log waits for the answer, and the
  profile's keeps syncing.
- **This device started it.** Flutter's Replace and Delete All My Data for a server profile sync first,
  so changes to what they do not replace are sent, then reload without asking. If a reset was already
  waiting, the user is asked about that one first and nothing is replaced.

### A database file put back from an older copy is treated as a restore of everything

Restoring an SD card image, or copying `mytv.db` back, rewinds the database with nothing in it to say so.
Devices would ask for changes after a point the server has not reached, miss new ones logged below it,
and never resend the changes the server lost.

Only a device remembers further, so when it reads the generations it sends the generation and cursor it
last synced against, and the run of the server it last synced during. Each run has a number and a random
id (`server/serverStarts.ts`). A time or a bare counter would not do, because both come back with the
copy and then move on as usual. With the generation unchanged, either of these is a rewind:

- **The server has no such run**, or another under that number. This catches any copy taken while the
  server was stopped.
- **The cursor is past the end of the log.** This catches a copy taken while the server ran, until
  changes logged since the restore pass the cursor.

A run older than the ones the server keeps says nothing, so the cursor decides. The household log is
checked as well as a profile's, or a device with only private profiles would never notice.

A rewind raises every generation at once, so each device asks its usual reset question. A device whose
generation already differs is asked anyway and raises nothing, so one rewind is acted on once.

## Timestamps

Every stored or transmitted instant is an integer of UTC epoch milliseconds: database columns, API
responses, operations, backups and browser storage. An integer has one representation, so comparing and
sorting need no care about time zones, precision or text format. Sync push and the show and source edit
routes refuse any other format (`server/timestamps.ts`), and backups old enough to hold text timestamps
are refused.

Calendar dates such as `lastAiredDate` and TMDB air dates stay `YYYY-MM-DD` text, because they name a day
rather than a moment. Both clients read them as that day in local time.
