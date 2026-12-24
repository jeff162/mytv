# Profiles: Editor and Private Profiles

How a profile looks, whether it syncs, and how a device settles which server it is talking to. The
use case behind most of it: someone who wants to run on their own device. There is a household server,
because that is where updates come from and how shows are shared with people in the house, but their
profile stays private on the device. Visiting another household's server is a separate project,
[guest-connections.md](guest-connections.md).

## Where things stand

- **The profile editor is shared by Create and Edit** in both clients, with a live preview of the
  picture. Flutter's adds a choice between **Sync with server** and **Local to device**, two named
  options rather than a switch, because a switch names only one side and its off position read as
  disabled. A profile is either a household profile, on the server
  and synced, or private, kept on the device with its data never sent (only its identity is
  registered, for household sends; see below); "Public" was rejected as the
  opposite word, because a household profile is visible only to the household. The code and API call
  it private, but the UI says where it is kept: "Local to device" in the editor, "Device only" in the
  chooser. "Private" suggests hidden from the household, which it is not once it can take household
  sends. What sets it apart is that it lives on one device, so the labels say that. A household profile
  created while the server cannot be reached is not private but waiting to join, and joins by itself
  on the next sync that reaches the server; the chooser marks private and waiting profiles
  ([architecture](../architecture.md#local-first-sync-model)). The device a server profile
  belongs to can make it Local to device, which takes it off the server and the household's other
  devices; on every other device the choice is locked. That is the device that made it, until the web
  app's editor gives it to another device or the household. Its name and picture are synced like any other edit, so
  they can be changed offline. A device's copy kept after a reset stays a recovery state with its own banner.
- **Private profiles take part in household sends.** Each is registered on the server by identity
  (name, picture and the device's name), so the household can send to it and it can send, and it
  accepts a send on its device with the share-code rules
  ([architecture](../architecture.md#sharing--import-bundles)). The web lists the registrations under
  the profile picker, so one whose device is gone can be removed.
- **A device lists its own profiles**, and Flutter's editor removes a server profile from the device
  only, leaving it on the server ([architecture](../architecture.md#local-first-sync-model)). The web
  deletes any profile from the server. Deleting one from a device needs its own design: when a profile
  disappears from the server, the devices that used it keep their data as a device-only copy rather than
  lose it, so every other device using it would be left holding one.

## Settling the server

Every request to the server takes its address from one gate, which settles the server first: whether
this is the server the device knows or a different one, the switch question
([architecture](../architecture.md#cross-system-backup-warnings)). A database put back from an older copy
is noticed when a device reads the sync generations, by the run of the server it last synced during and
how far into the log it has seen ([architecture](../architecture.md#local-first-sync-model)). One more
question belongs in the same opening negotiation if guest connections are built: whether this device is
home or a guest ([guest-connections.md](guest-connections.md#joining-as-a-guest)), which needs a native
app.

## Questions to settle

- **Household sources and private profiles.** Proposed design below, waiting for the user's review.
- **Removing a profile from the server.** Two things need the server to know which devices use a
  profile, which it does not track today: deleting a server profile from a device, offered only once no
  other device uses it or with a warning naming the ones that do; and Add Profile showing which devices
  already use each profile, which would help pick the right one of two with the same name.

## Private profiles using the household source list (proposed)

Status: designed on 2026-12-23, waiting for the user's review before it is built. A private profile
cannot use the household list today, not because the list is private (it is shared by definition) but
because of how sync works: every request for the household log acts as a profile that uses the list,
the server refuses `/api/sync/*` for a profile with no row in `profiles`, and whether a profile uses the
list is `profiles.useHouseholdSources`, which a registration does not have. The use case it serves: a
profile kept on its own device by someone who lives in the house and uses the household's services.

The design:

- **The registration carries the choice.** `private_profiles` gains `useHouseholdSources` (a schema
  migration, and the full backup's export and import of registrations carry it). The device already
  registers a private profile on every sync (`PUT /api/share/private-profiles/:id`), so the flag goes
  with it. Only one device holds a private profile, so its flag has no other writer.
- **Sync lets a registered private profile through for the household log only.** The sync guard in
  `server/routes/sync.ts` accepts a registration's id for `?scope=household` when its flag is on, and
  refuses it for its own log as now, so none of its own data can reach the server. The household log
  already takes only household source changes. A registration with the flag off gets the usual 409
  `householdSourcesNotUsed`.
- **The server counts registrations as users of the list.** `householdSourcesInUse` and
  `dropHouseholdSourcesIfUnused` count registrations with the flag, so the list is not deleted while a
  private profile still uses it. Removing a registration (from its device or the web's Remove) drops the
  list if that was its last user. Keep this separate from `usesHouseholdSources`, which
  `getSourceScopeId` uses for the web app's routes, so nothing else changes meaning.
- **Joining only a list in use.** A private profile can turn on Household Sources only while another
  profile uses the list. Starting the list would copy the joiner's own list into it, and a private
  profile's list is not on the server; sending it for that is a path of its own for a rare case. When
  nobody uses the list, the Settings note says it needs a profile on the household server to start it.
  A profile waiting to join the server gets the choice once it has joined.
- **Order on the device, as for a server profile.** A private profile's sync registers first and then
  runs the household log while the profile uses the list. On a leave, queued household changes are sent
  while the server still counts the profile as using the list, then the registration is sent with the
  flag off. Joining and leaving work offline while the device holds the household list, as now. A leave
  that adds the household's sources to the profile's own list does it on the device
  (`addHouseholdSourcesToOwn`), since the own list is only there.
- **Taking a profile local keeps its choice.** The server registers it with the profile's flag, so it
  stops merging the household's sources into its own and leaving the list (`takeProfileLocal` calls
  `keepOnDeviceOnly` with `leftHousehold`, which goes).
- **It also settles a known gap.** A profile that uses the household list and disappears from the
  server is kept as private with `useHouseholdSources` still on (`keepOnDeviceOnly` without
  `leftHousehold`), which today points it at a household list a private profile cannot sync and the
  device may drop. With this design it goes on using the list. Not verified end to end; check it when
  building.
