# Sync Scenarios

This document turns MyTV's sync model into concrete behavioral cases. It is a
manual-test guide and a source for server and Flutter tests. The web/server
application remains the reference for normal show-management outcomes; these
cases focus on the local-first and multi-copy behavior that the web-only app
does not exercise alone.

For the underlying model, see [architecture.md](architecture.md). For where
Flutter deliberately differs from the web app, see
[client-differences.md](client-differences.md).

## How to use these scenarios

- Use separate named profiles and devices where possible. Record the profile
  ID and device IDs when diagnosing a failure.
- Observe both UI state and durable state: Flutter's local SQLite rows and
  queue, server rows, sync operations, and device cursor when relevant.
- Do not declare sync correct merely because a request returned 200. A repaired
  local database must also refresh the visible Flutter snapshot.
- Turn a discovered regression into a focused test at the lowest meaningful
  layer, then retain the scenario here if it remains a useful end-to-end case.

## Core scenarios

### 1. New standalone device creates a profile

**Setup:** Start Flutter with no local database and no reachable
server.

**Action:** Name the device, create a profile, add a show, and restart Flutter.

**Expected:** The profile and show remain available offline. No synthetic or
unnamed default profile is created. The welcome flow does not reappear after
the active profile is persisted.

### 2. Device joins an existing server profile

**Setup:** A server profile already has shows, sources, recommendations, and
contacts. Start a fresh Flutter installation.

**Action:** Discover or enter the server, select it, then select the existing
profile.

**Expected:** Flutter verifies the server identity, stores the profile's
current server rows with the cursor they match in one step, and only then makes
the profile active and displays its data. If the server becomes unreachable
partway, the device says the profile could not be loaded, nothing of it is
kept, and choosing it again retries. The server URL remains a durable
hostname/manual address where available rather than replacing it with a
discovered IP address.

### 3. Device-created profile becomes server-visible

**Setup:** Create two profiles and data while Flutter cannot reach the
server: one with **Sync with server**, one with **Local to device**.

**Action:** Let the server answer (any sync: a change, a tab switch, the app
coming back). Then edit the private profile, choose **Sync with server** and
save.

**Expected:** Until it is reached, the profile made with Sync with server waits to join:
the chooser marks it "Waiting to join", and it is not synced. On the first sync
that reaches the server it last synced with, it is added by itself, active or
not, and the user is told. The private profile stays on the device: Flutter
does not sync it, and the server refuses sync for a profile it does not have,
so none of its data reaches the server, until Sync with server is chosen. Only its
name, picture and the device's name are registered there, so household sends
reach it; choosing Sync with server ends the registration and keeps its waiting sends. Either
way, the same stable profile ID is on the server, belonging to that device,
with everything queued while it was on the
device alone, all in one step. The web and other devices then see the profile
and its data, never the profile without it. If the server cannot be reached,
the profile keeps waiting; if it refuses the add, the profile becomes private,
with its data, and the user is told why. A profile deleted on the server while
this device kept it becomes private, keeping its data, so it is not published
again on its own, and is added back the same way, with its current shows,
recommendations and friends. Its name may duplicate another profile name; the
chooser disambiguates the device's profile by client name without
treating the name as identity.

### 3a. A device takes a profile that belongs to it local

**Setup:** A profile made on a Flutter device and synced with the
server, using the household source list, with a second device that has added
it and holds an unsent change to it. A household send waits for it.

**Action:** On the device it belongs to, edit the profile, choose **Local to
device**, save and confirm. Then open the editor on the second device, and
sync it.

**Expected:** On the second device, and for an unowned profile, the choice is
locked and the note says who the profile belongs to, or that no device owns it,
and that the web app can give it to this device. The device it belongs to
syncs first, then the server removes the profile's data and keeps
only its name, picture and device name, and that it uses the household list, so
the waiting send stays and household sends keep working. The device keeps
everything, the profile is now Device only, and it goes on using the household
list: source changes still go both ways. The web
app no longer lists the profile, but lists it under the profile picker as a
device's profile. The second device drops the profile on its next load or
sync, with its unsent change and without a message, and asks who is watching
if it was the active profile. Choosing **Sync with server** on the first device
later puts the profile back with all of its data. Offline, the choice cannot
be changed.

### 3b. The web app gives a profile to another device

**Setup:** A profile that belongs to one Flutter device, with a second device
that has added and synced it.

**Action:** Close the app on the first device. In the web app, edit the
profile, choose the second device under **Belongs to** and save. Open the app
on the first device. Then repeat from the start, but take the profile local on
the second device before opening the first.

**Expected:** **Belongs to** lists **unowned (server profile)** and, by name, the
devices that have synced the profile recently. The first device says once that the profile now
belongs to the second device, keeps its copy, still syncs it, and shows Local
to device locked. The second device can now choose it. In the repeat, the
first device drops its copy, although it last knew the profile as its own, and
says that the profile now belongs to another device, which made it Local to
device. The second device keeps the profile.

### 4. Ordinary watched update on reachable Wi-Fi

**Setup:** Flutter and server use the same profile and a show has an available
next episode.

**Action:** Press Watched once in Flutter.

**Expected:** Flutter advances the local row immediately and displays the
normal undo notification. The first opportunistic sync attempt begins after a
short 500 ms debounce, then pulls, pushes, reconciles, and refreshes the
visible snapshot. The web app reflects the resulting progress after its next
read/refresh.

### 5. Consecutive watched updates batch safely

**Setup:** As above.

**Action:** Press Watched several times in quick succession.

**Expected:** The local counter advances for every action. The first action is
not held for the full normal debounce; subsequent nearby actions use the
normal batching delay. The eventual server state reflects all valid advances,
not only the first or last queue entry. Undo notifications remain individually
actionable.

### 6. Offline edits survive a restart

**Setup:** Disconnect or stop the server after Flutter has an active profile.

**Action:** Update show progress, edit a source, add a recommendation, and
restart Flutter before reconnecting.

**Expected:** Local changes are present and queued after restart. Automatic
sync backs off after an unreachable attempt rather than repeatedly producing
network failures. Manual sync can make an immediate attempt. Once the server
is back, the first screen load that reaches it (the connected dot turning on)
syncs the queued changes without an edit or manual sync.

### 7. Stale watched progress is rejected and repaired

**Setup:** Flutter and the server share a profile and show. Advance progress on
the server beyond Flutter's local copy. Without first pulling, advance the
show once in Flutter.

**Expected:** Flutter updates optimistically, then the server rejects the
stale operation if it does not advance farther than server progress: the
farther position wins by rule. Flutter discards that queued operation, tells
the user in a toast that newer progress from elsewhere won (naming the show),
records the rejection, refreshes from the canonical snapshot, and updates the
visible card to the server position. No manual sync should be required to make
the screen truthful.

### 8. Concurrent forward watched progress resolves forward

**Setup:** Two clients start at the same progress. One advances to a later
episode while offline; the other advances the server copy to an earlier later
episode.

**Action:** Synchronize both clients.

**Expected:** The farther watch position wins when the stale operation is an
advance. The result must not move a user backward merely because the server's
version changed first. Test restart/re-watch behavior separately because it is
not simply "highest episode always wins."

### 8a. Marks on single episodes

**Setup:** Two Flutter devices share a profile and a show. Take both offline.

**Action:** On one, skip an episode and watch the next one. On the other, mark the skipped episode watched
later. Reconnect both.

**Expected:** The later mark stands on both, and the position moves forward: a mark and a progress edit do not
refuse each other. A skip made on a show deleted elsewhere is dropped without a message of its own; a watched
mark is an edit of the show, so it is held for the user like any other. Keeping that show ("Keep this")
brings its marks back with it. When one device moves the position back over a watched mark and the other moves
it forward, the farther position wins, and the mark the move back cleared stays watched on both.

### 8b. A collision no rule settles is held for the user

**Setup:** Two Flutter devices share a profile and a source. Take one offline.

**Action:** On the offline device, rename the source. On the online device,
rename it differently (or suspend it, for a different part of the source, and
delete a show the offline device then edits). Bring the offline device back.

**Expected:** The server refuses the returning device's rename, and the device
holds it: its own name stays on screen, and its other changes sync. A suspend on the other device does not collide with a rename and both
apply. An edit to a show deleted elsewhere is held too. A held change
stays held over later syncs until the user decides, and settles by itself if
the other device's change comes to match it. With the profile on the household list, a source changed by another
profile's device collides the same way.

**Deciding:** A banner says how many changes need a choice; tapping it shows
each held row with both versions. "Keep this" sends this device's version on
the next sync and both devices end with it (the rename; the edited show,
created again). "Use server's version" puts the other version on this device
(the other name; the show removed here too). A delete held against an edit
works the same way: keeping it deletes the show everywhere, using the other
brings it back on this device. Closing the dialog leaves the change held.

### 8c. Edits to different fields of a show both keep

**Setup:** Two Flutter devices share a profile and a show at S1E3. Take one
offline.

**Action:** On the offline device, rate the show. On the online device, press
Watched twice (S1E5) and edit the comments. Bring the offline device back.
Repeat, but rate the show on both devices, the online one second.

**Expected:** Both devices end with the rating, S1E5 and the new comments:
the offline rating does not wind progress back to S1E3, and the later
Watched click does not drop the earlier rating. Nothing is held for the user.
When both devices rated the show, the newer rating wins on both, and the
returning device says in a toast that its change was skipped for newer data.
When the offline device changed the rating and the comments in one edit and
only the rating was newer elsewhere, its comments apply and the toast names
the rating.

### 9. New device gets a snapshot, not historical reconstruction

**Setup:** Create profile data through the web app, including rows that predate
native sync registration. Start a new Flutter installation.

**Action:** Join the existing profile.

**Expected:** Current shows, sources, recommendations, and contacts appear
from canonical server endpoints even if no useful retained operations exist
for them, with their posters and TMDB details. The newly seeded client then begins incremental sync at the current
server cursor.

### 10. A device that missed purged changes refreshes safely

**Setup:** Register a device, keep it away beyond
`MYTV_SYNC_DEVICE_ACTIVE_DAYS`, then make server-side changes and let another
device of the profile sync, so the server forgets the absent device and purges
past its cursor.

**Action:** Reconnect the old device with queued edits.

**Expected:** The server finds the device's cursor older than its purge point
and requires a snapshot refresh instead of accepting stale pushes against
discarded history. With queued edits, Flutter keeps them and asks whether to
reload from the server (dropping them) or keep this device's copy, as for a
reset (scenario 15). Without any, it refreshes its canonical copy without
asking. The device can return; it is not permanently blocked. A device away
just as long whose cursor the log still covers syncs normally.

### 11. Operation-log retention respects active acknowledgments

**Setup:** Connect two active devices to one profile, then create server or
device operations.

**Action:** Let one device pull without acknowledging, then let it apply and
acknowledge. Repeat for the other device.

**Expected:** Pulling alone does not advance the retention floor. Operations
remain until every active device has durably acknowledged them. Devices beyond
the active window are forgotten, no longer hold the floor, and recover through
a snapshot on return (scenario 10). Tombstones whose delete was purged are
removed with it.

### 12. A profile keeps its own sources until it joins the household list

**Setup:** One profile uses the household list. A Flutter device joins a
second profile that uses its own list, and adds a source with the same name as
a household one and one the household list lacks.

**Action:** Sync, then turn on Household Sources for the second profile on
the device. Add a source to the household list from the first profile, and
pause the household's same-name source on the device. Then turn Household
Sources off with Restore my old sources. Turn it on again, and off with Add the
household sources to mine, once online and once offline.

**Expected:** Before joining, the device's sources sync with its profile's
own list on the server and the household list is unchanged. On joining, the
second profile shows the household list, which gains neither of its sources,
and both profiles see the same list. Changes to the household list reach each
side on the next sync. After leaving with Restore, the device and the web app
show the profile's own list as it was, and the first profile keeps the
household list. After leaving with Add, the own list has every household
source, the same-name one paused as the household's is, and keeps the one the
household lacked; offline, the device's merge reaches the server on the next
sync and the web app shows the same list. A profile's setting is the same on
every device and in the web app: turning it on in one reaches the others on
their next sync.

### 12a. A private profile uses the household list

**Setup:** A Flutter device with a profile that is Local to device, and a
profile on the server that does not use the household list.

**Action:** Open **Settings > Options** for the private profile. Turn on
Household Sources for the server profile, sync the device, and turn it on for
the private one. Change a source on each side and sync. Then turn it off for
the server profile, and on the web remove the private profile from the list
under the profile picker. Sync the device again.

**Expected:** At first the switch is locked, and the note says it needs a
profile on the server to turn it on first. Once it is on for both, source
changes go both ways, and none of the private profile's shows, friends or own
sources reach the server. The private profile keeps the list going after the
server profile leaves it. Removing the private profile on the web deletes the
list, so the device asks whether to keep the household's sources or go back
to the profile's own. Until that is answered the profile goes on showing the
household's sources, and a banner brings the question back.

### 12b. A profile is deleted from the server while two devices use it

**Setup:** Two Flutter devices sync one profile, which uses the household
list, as another profile does. The second device holds an unsent change.

**Action:** Delete the profile in the web app. Sync the first device, then the
second.

**Expected:** Both keep the profile as Device only with its data, the second
with its unsent change, and both go on using the household list. If no other
profile used the list, each asks what to do with its sources, as in 12a.

### 13. Invalid or duplicate source changes do not spread

**Setup:** Create a source operation that duplicates a canonical name or forms
an invalid alias/provider relationship.

**Action:** Synchronize.

**Expected:** The server rejects it, does not broadcast it as a valid
operation, and Flutter removes the rejected duplicate/operation before
reconciling with the canonical server list.

### 14. Future episodes do not create premature new releases

**Setup:** A caught-up show has metadata for a future-dated episode or an
announced season with no aired episode.

**Action:** Compare web and Flutter Watch Now and Library state before and
after the release time.

**Expected:** The show stays caught up before an episode is available. Once an
episode is available, it returns to Available with the correct first
unwatched episode. This must remain true after sync, not merely
in one local UI.

### 15. A restore or wipe on the server reaches devices

**Setup:** Two Flutter devices sync one profile. One goes offline and makes
edits. Both profiles use the household list, and the second has a device of
its own.

**Action:** Replace the profile from a backup on the web (or Delete All My
Data), then bring the offline device back.

**Expected:** Before sending or applying anything, the returning device finds
the profile's sync generation changed and asks: reload from the server, which
drops its unsynced edits (the prompt counts them), or keep its copy, which
stops syncing that profile on this device until the user reloads it from the
banner or Sync. The online device asks too. When the backup was taken while
the profile used the household list, the Replace restores that list too: the
second profile's device reloads it without asking, or with unsent household
source changes asks, with reload as the only choice, and its show edits keep
syncing while it decides.

The household list is reset in the same way when a profile joins and nobody
else uses it, which starts the list from that profile's, and when the last
profile leaves, which deletes it.

A database file put back from an older copy (an SD card image, or the file
copied with the server stopped or running) is asked about the same way, for
every profile and for household sources, once any device syncs: the server no
longer has the run it last synced during, or the device has seen further into
a profile's log than the server now goes. Try it by copying the database with
the server stopped, syncing a change from a device, stopping the server and
putting the copy back.

### 16. A server restored from another system becomes a new system

**Setup:** A Flutter device syncs a profile with server B. Make a full backup
of server A, which has a profile with the same id.

**Action:** Replace server B from server A's full backup in the web app, then
open the Flutter app.

**Expected:** Server B now has a new install id and announces it over mDNS.
The device stays offline and asks whether to switch to the server now at its
address. While it asks, an edit or a tab switch sends nothing to the new
server and the profile stays a household profile. A device left open during
the Replace asks the same way at its next request, which the server refuses.
Staying offline asks again on the next start. Switching connects, and
the profile's first sync asks whether to reload it from the server or keep
this device's copy. A profile the device used that server A's backup lacks
stays on the device as a private profile, with its data. A private profile that used the household list is
asked whether to keep the household's sources, as in 12a, whether or not the new
server has a list. A full Merge, or a Replace from server B's own backup,
keeps B's id and asks nothing at connect.

### 17. The web app's offline queue

**Setup:** The web app open on a profile that a Flutter device also syncs.
Stop the server, or block it from the browser, so the web app shows Offline
Mode.

**Action:** In the web app, rate a show, mark an episode watched on a second
show and add a third. Then, on the Flutter device, change the first show's
notes and move the second show's progress further, and sync. Bring the server
back, and close the web tab while the queue is still replaying once.

**Expected:** Nothing queued is lost by closing the tab: reopening it sends
what was left, in the order it was made. The rating and the new show arrive;
the device's notes stay, because each field goes to its newest edit and the
web edit carries the time it was made. The watched episode is refused because
the device moved that show first, and the web app says one change wasn't
saved. An edit of a show deleted on the device meanwhile is reported too, as
made to something deleted. A queued change made before a Replace or Delete All My Data on the
server is refused the same way and reported, rather than applied to the
restored rows. A queued request that fails because the server is still down,
or a proxy answers for it, stays queued.

### 18. One title added in two places becomes one

**Setup:** Two Flutter devices share a profile. Take one offline.

**Action:** On the online device, add a TMDB show, set its progress to S2E3 and
write notes. On the offline device, add the same show, write other notes and
record who recommended it. Bring it back. Repeat with Find on TMDB on a show
entered by hand, with accepting one recommendation on both, with adding one
recommendation on both, and with the web app offline in place of the device.

**Expected:** Once both have synced, each lists the show once, at S2E3, with
both notes and everyone who recommended it. Nothing is held for the user and
no message is shown. An edit made to the removed copy before its device
learned of this arrives on the copy kept: a rating applies, notes are added,
and an episode counts only if it is farther. Deleting the removed copy leaves
the show. Two shows of one name entered by hand stay two.

## Useful diagnostics when a scenario fails

1. Capture the active profile ID, Flutter device ID, server instance ID, and
   configured server URL.
2. Record the local show/source row, queued operations, cursor, and rejected
   operation report before resetting anything.
3. Compare the server's live row, relevant `sync_operations` records, and the
   `sync_devices` cursor/last-seen row.
4. Check whether the failure is in local mutation, push acceptance, pull,
   canonical snapshot reconciliation, persisted data, or UI refresh.
5. Preserve timestamps in UTC and distinguish operation transport sequence from
   row timestamps and concern versions.

The development runbook contains reset and mDNS diagnostics:
[DEVELOPMENT.md](DEVELOPMENT.md).
