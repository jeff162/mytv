# Household Sources and Search for Matches per Profile

Household sources become a choice each profile makes, with the same meaning in the web app and the
Flutter app. The shared list is kept as its own internal profile, which the server and each device
sync like any other. Search for Matches When Adding Shows becomes a profile setting too, so the
settings box holding both switches is about the profile and can be called **Options**.

Decided. Steps 1 to 5 of the [order of work](#order-of-work) are built; the rest is not.

## Why

Today the two switches in **App Settings** mean different things in each app:

- **Household Sources.**
  - In the web app it is server-wide (`householdSources` in `account_settings`). Whoever flips it
    changes the source list of every profile and every device. Turning it on copies the current
    profile's list for everyone; turning it off throws away every change made to the shared list.
  - In the Flutter app it is per device. It appears only while the server's switch is on, and decides
    whether that device joins the shared list. A device that does not join keeps a list that is not
    synced at all, not even within its own profile.
- **Search for Matches When Adding Shows.** Server-wide in the web app (`enableAI` in
  `account_settings`); stored on the device in the Flutter app.

Shared-list changes made by other profiles reach a Flutter device only through the comparison against
the whole household list that every sync makes, and moving between lists means discarding rows and
reloading, with a reset prompt when anything is unsent.

## The model

- **Both switches belong to the profile.** They sync like the profile's name, so every device using the
  profile and the web app show the same values. The box holding them is renamed from **App Settings**
  to **Options** in both apps.
- **Search for Matches** is on for a new profile.
- **Household Sources: a profile uses the shared list or its own list.** A new profile starts using the
  shared list if one exists (some profile uses it), and its own empty list otherwise.
- **The shared list is an internal profile.** Its rows are stored under the scope id `__household__`,
  as they are today. The id cannot be mistaken for a real profile's, which is a UUID. It has no row in
  `profiles` and appears on no screen.
- **Each profile keeps its own list while it shares.** Nobody edits it while the profile uses the
  shared list; it is there to go back to.
- **Joining.**
  - If no other profile uses the shared list, it is replaced by a copy of the joining profile's own list
    (new ids, alias and provider links remapped, as `promoteToHousehold` does today) and the household
    generation is raised.
  - Otherwise the joining profile's list is merged into the shared list: a source with the same name
    (ignoring case, as the server's name check does) takes the shared version, and the joining profile's other sources are
    added. This is the rule Flutter's opt-in uses today (`mergeHouseholdSourcesOnOptIn`).
- **Leaving.** The confirmation offers two choices:

  > You joined Household Sources on 3 March. Your list from before then had 12 sources.
  >
  > [ Restore my old sources ] [ Copy the household sources ] [ Cancel ]

  - **Restore my old sources** switches the profile back to its own list, unchanged. This is for
    someone who joined by accident.
  - **Copy the household sources** replaces the profile's own list with a copy of the shared list, then
    switches to it. This is for someone who has shared for a while and no longer knows what their old
    list held.
  - If the profile had no sources before joining, the sentence says so and the first button reads
    "Start with no sources".
- **The last profile to leave deletes the shared list.** The server deletes the `__household__` rows and
  raises the household generation when it applies the leave. The next profile to join starts it again
  from its own list, so a kept list would never be read.
- **Shows are unaffected.** A show names its service by source name (`shows.service`), not by id, so
  switching lists never breaks a show.

## Offline

- **The web app** needs the server for both switches, as for any other edit.
- **The Flutter app** can switch Household Sources offline whenever it holds the shared list:
  - **Leaving** always works offline, since a profile using the shared list holds it. Restore switches
    back to the profile's own list, which the device holds. Copy copies the device's shared rows into
    the profile's own list and queues them as ordinary source changes. The device keeps its copy of
    the shared list until the server has applied the leave, so until then turning the switch back on
    simply undoes it.
  - **Joining** works offline when another profile on the device uses the shared list. The device merges
    the profile's list into its copy and queues the additions under `__household__`. A name added
    elsewhere in the meantime is caught by the server's name check.
  - **Otherwise the switch is greyed out while the server cannot be reached**, because the device has no
    shared list to join or to delete.
- **The setting change is queued like any profile edit.** The server applies the join or leave when it
  arrives, including deleting the shared list after the last profile leaves. If the shared list was
  deleted or restored in the meantime, the household generation check refuses the queued shared-list
  changes, as for any household reset.

## Server

- **The settings.** `useHouseholdSources`, `householdJoinedAt` and `searchForMatches` on `profiles`. The
  joined date and the count of the profile's own sources fill in the leave dialog. Whether any profile
  uses the shared list is a query, not a stored count.
- **Choosing the list.** `getSourceScopeId` in `server/sourceScope.ts` returns `__household__` when the
  request's profile uses the shared list, instead of when the server-wide setting is on.
- **Join and leave.** `server/services/householdSources.ts`. The web app sends
  `PUT /api/profiles/:id/household-sources`, and a Flutter device a queued profile change, both with
  `useHouseholdSources` and, to leave, `householdLeave` (`restore` or `copy`); `GET` on the same path
  gives the joined date, the count of the profile's own sources, and whether another profile uses the
  shared list. Each runs in one transaction when
  the server applies it, from the web app's request or a Flutter device's queued change: the setting, the copy or merge, the generation where it
  changes, and the sync operations below. Leave carries the choice (restore or copy). A Flutter device
  that already merged or copied offline sends those rows as ordinary changes, and its join or leave
  says so (`householdListsSent`), so the server does not repeat the copy or merge.
- **Sync log for the shared list.** Changes to the shared list are logged under `__household__`, with its
  own sequence, deletion records and log floor, instead of under the profile that made them. A device
  registers for `__household__` as for a profile (`sync_devices`). A pull or push names which of the two
  it is for.
  - A push of a shared-list change from a profile that does not use the shared list is refused.
- **What other devices see.**
  - The setting change is logged under the profile, so the profile's other devices pull it.
  - The merge on join is logged under `__household__`, so devices using the shared list pull it.
  - Copy on leave is logged under the profile as ordinary source changes, so the profile's other devices
    pull the new list.
- **The server-wide settings go.** `householdSources` and `enableAI` leave `account_settings` and
  `/api/account-settings`, along with `promoteToHousehold` and `demoteToPerProfile`. The household
  toggle reset added in December (the generation raised by the server-wide switch) goes with them.
  `showRecommendations` is not part of this change.

## Flutter app

- **The shared list is stored once per server** in the local `sources` table under `__household__`,
  however many profiles on the device use it. Each profile's own list stays under the profile's id.
- **Sync runs for two profiles.** After the active profile, a sync pulls and pushes `__household__` when
  the active profile uses the shared list, with its own cursor and device registration. The household
  generation applies only to that run.
- **Queued changes carry their list.** A change made to the shared list is queued under `__household__`
  and goes there even if the profile leaves before it is sent.
- **Switching lists is local.** When the profile's setting changes, here or pulled from elsewhere, the
  device shows the other list it already holds. It drops its copy of the shared list once none of its
  profiles use it and the server has applied the last leave.
- **Search for Matches** reads the profile's setting instead of the device's
  (`searchForMatchesWhenAddingShowsKey`).
- **What goes:**
  - the per-device opt-in (`useHouseholdSourcesKey`) and its dialog;
  - the comparison against the household list in the snapshot pass;
  - "Stop using household sources on this device" in the household reset prompt, which offers only a
    reload.
- **Private profiles** cannot use the shared list, because they live on the device and the server does
  not sync for them ([profiles.md](profiles.md#questions-to-settle)). They keep Search for Matches as a
  setting of their own.

## Web app

- **App Settings becomes Options,** holding the same two switches, now the profile's.
- **Household Sources** gets the join and leave confirmations described above.
- **The web app keeps no copy of either list;** the server answers each request from the profile's
  current list. A queued offline edit to a source in the list the profile has since left is refused,
  because the source id is not in its current list.

## Existing servers

There is one installation today, and every profile on it uses the shared list. The migration:

- **Household Sources:** server-wide switch on, every profile joins, dated to the migration; off, none
  do. Each profile's own list, kept since the switch was turned on, is what "Restore my old sources"
  brings back.
- **Search for Matches:** every profile takes the server-wide `enableAI` value. The Flutter app's device
  setting is dropped.

## Backups

- A profile backup carries the profile's two settings in its profile row and its own source list, and
  the shared list too when the profile uses it. `sources` stays the list the profile uses, so an older
  restore reads a new backup as before, and `ownSources` is the profile's own list while that is the
  shared one.
- A profile restore keeps the target profile's current Household Sources setting, as profile restores
  keep account settings today. The backup's own list goes to the profile's own list, and its shared
  list to the shared list when the target uses it. A target using its own list takes the shared list
  when the backup has no own list, as in a backup from before this change.
- Replace takes Search for Matches from the backup; a Merge keeps the target's.
- A full backup carries every profile's settings and the shared list. Older backups are read as in the
  migration above: `householdSources` on means every profile in the backup joins, and `enableAI` sets
  every profile's Search for Matches.

## Order of work

1. Server: the profile settings, the migration, `getSourceScopeId`, join and leave.
2. Server: logging the shared list under `__household__`, device registration and pushes for it.
3. Web app: Options, the two switches as profile settings, the join and leave confirmations.
4. Flutter: storing the shared list under `__household__`, sync for two profiles, the switches as
   profile settings, offline join and leave, removing the per-device opt-in.

   Steps 3 and 4 also bump the API protocol version (`shared/protocol.json`), once for the whole
   change: step 1 removed `householdSources` and `enableAI` from `/api/account-settings`, and the
   clients' new shapes come with these steps.
5. Backups. Until this step, the server test "a device backup has the server's current format and
   columns" fails on purpose: the device backup fixture (`test/fixtures/backup-export.json`) lacks the
   profile's new columns, and it is the Flutter export's expected output, so it changes with that
   export rather than being edited to pass.
6. Docs: replace ADR-007 with a decision for this model and update ADR-016; update source scoping, the
   generations paragraph and account settings in `architecture.md`, scenario 15 in
   `sync-scenarios.md`, and the user guide. In the backlog, remove "Push household sources out to all
   profiles" and "Optional source duplicate review UI" from `misc.md` (the first is covered by Copy the
   household sources; the second was decided against), correct its note that Search for Matches and
   Household Sources are device settings, remove "Household sources start off" from `flutter-web.md`
   (the device opt-in goes), and update the host's household sources in `guest-connections.md` to
   depend on the profile's setting.

This lands before [removing the account](remove-account.md), which then has only `showRecommendations`
left in account settings.
