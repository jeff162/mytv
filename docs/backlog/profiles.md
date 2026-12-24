# Profiles: Editor and Private Profiles

How a profile looks, whether it syncs, and how a device settles which server it is talking to. The
use case behind most of it: someone who wants to run on their own device. There is a server,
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
  app's editor gives it to another device or leaves it unowned. Its name and picture are synced like any other edit, so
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

- **Removing a profile from the server.** Two things need the server to know which devices use a
  profile, which it does not track today: deleting a server profile from a device, offered only once no
  other device uses it or with a warning naming the ones that do; and Add Profile showing which devices
  already use each profile, which would help pick the right one of two with the same name.

## Private profiles using the household source list

Status: designed and reviewed, ready to build. A private profile cannot use the household list today,
not because the list is private (it is shared by definition) but because of how sync works: every
request for the household log acts as a profile that uses the list, the server refuses `/api/sync/*` for
a profile with no row in `profiles`, and whether a profile uses the list is
`profiles.useHouseholdSources`, which a registration does not have. The use case it serves: a profile
kept on its own device by someone who lives in the house and uses the household's services.

### On the server

- **The registration carries the choice.** The device already registers a private profile on every sync
  (`PUT /api/share/private-profiles/:id`), so the choice goes with it. The server keeps it per profile
  and device, because several devices can hold a private copy under one id: each keeps its own when a
  profile they used disappears from the server, or when they move to another server. With one flag per
  profile, a copy that doesn't use the list could delete it for one that does. This needs a schema
  migration and a new protocol version (`shared/protocol.json`), and the full backup's export and
  import carry it.
- **Sync lets a registered private profile through for the household log only.** The sync guard in
  `server/routes/sync.ts` accepts a registration's id for `?scope=household` while the registration uses
  the list, and refuses it for its own log as now, so none of its own data can reach the server. The
  household log already takes only household source changes. A registration that doesn't use the list
  gets the usual 409 `householdSourcesNotUsed`. `GET /api/sync/generations` needs the same treatment: a
  household sync reads it first, today without the scope.
- **A device with only private profiles notices a database put back from an older copy.** That check
  runs only when a device syncs a profile's own log, so the household log needs it too, or such a device
  would miss changes until another one noticed.
- **The server counts registrations as users of the list.** `householdSourcesInUse` and
  `dropHouseholdSourcesIfUnused` count them, so the list is not deleted while a private profile still
  uses it. Removing a registration (from its device or the web's Remove) drops the list if that was its
  last user. Keep this separate from `usesHouseholdSources`, which `getSourceScopeId` uses for the web
  app's routes. Two effects follow: a new web profile starts on the household list even when only a
  private profile uses it, and the registration of a lost device keeps the list until someone removes it.
- **The server says when there is no list.** A registration that asks to use the list is accepted only
  while the list has a user, itself included. Otherwise it is stored as not using it and the answer says
  why, because a list that is gone would otherwise look like an empty one and the device would replace
  its copy with nothing.

### On the device

- **Joining only a list in use.** A private profile can turn on Household Sources only while another
  profile uses the list. Starting the list would copy the joiner's own list into it, and a private
  profile's list is not on the server; sending it for that is a path of its own for a rare case. When
  nobody uses the list, the Settings note says it needs a profile on the server to start it. The device
  sees only server profiles' choices today, so the server has to tell it whether the list is in use, and
  has the last word when the join arrives. A profile waiting to join the server gets the choice once it
  has joined.
- **Order, as for a server profile.** A private profile's sync registers first and then runs the
  household log while the profile uses the list. On a leave, queued household changes are sent while the
  server still counts the profile as using the list, then the registration is sent without it. The
  device has to hold the leave back until then, because registrations are sent for every private profile
  on each sync, not only the active one, and before a household send. Joining and leaving work offline
  while the device holds the household list, as now. A leave that adds the household's sources to the
  profile's own list does it on the device (`addHouseholdSourcesToOwn`), since the own list is only there.
- **Private profiles count as users here too.** `_dropUnusedHouseholdList` looks only at server
  profiles, so it would delete the list a private profile is using. `updateLocalProfile` rebuilds the
  profile without its Household Sources, so editing the name or picture would turn it off.
- **Delete All My Data and Replace leave the household list alone**, apart from what a Replace adds to it,
  as the device's versions work now. For a server profile they clear or replace the list for everyone
  using it, which a profile kept on one device should not do.

### When the list is gone, or the server is a different one

The list can be gone when the server deletes its last user, when that user's registration is removed on
the web, or after a restore. The server is a different one when the user agrees to switch: the native
app was pointed elsewhere, or a different system now answers at the same address, the only way it
happens in a home-screen app. In both cases the device asks what to do with the household's sources,
whether or not a different server has a list of its own, because that list is another one:

- **Keep them:** they are added to the profile's own list, as leaving with Add does.
- **Discard them:** the profile goes back to its own list as it was.

Either way the profile stops using the household list, and can turn Household Sources on again if the
server has one. A list that was only restored or started again on the same server is reloaded as now,
asking first only when changes to it are unsent.

- **Until the user answers**, the profile goes on using the device's copy, no source changes are sent,
  and closing the question brings it back later. Each private profile using the list gets its own
  question.
- **The copy is set aside for the question**, apart from `__household__`, with the unsent changes already
  in its rows and their queue dropped. Another profile on the device may use the new server's list in the
  meantime, and the two would mix. It goes once every profile has answered.

Server profiles need none of this: the server records which list each uses, and the list stays while
one does.

### Moving between the server and the device

- **Taking a profile local keeps its choice.** The server registers it with the profile's choice, so it
  stops merging the household's sources into its own and leaving the list (`takeProfileLocal` calls
  `keepOnDeviceOnly` with `leftHousehold`, which goes). `server/services/profileTakeLocal.ts` has to
  register the profile before it drops an unused list, or taking the last user local would delete it.
- **Sync with server keeps it too.** `POST /api/sync/profiles` creates the profile on its own list and
  deletes the registration, which would leave the household list without saying so, and could leave the
  list with no user. The request carries the choice instead. While a question about the list waits, it
  is answered first.
- **A profile that disappears from the server** is kept as private with `useHouseholdSources` still on
  (`keepOnDeviceOnly` without `leftHousehold`), which today points it at a household list a private
  profile cannot sync and the device may drop. With this design it goes on using the list, or is asked
  as above when it was the list's last user. Not verified end to end; check it when building.
- **Fix with it: a deletion mistaken for a take-local.** When a server profile is deleted on the web, the
  first device to notice keeps a private copy and registers it. Another device that used the profile,
  and that it doesn't belong to, then finds the registration, takes it to mean the profile was taken
  local elsewhere, and drops its own copy with its unsent changes. It should keep them, as the deletion
  may have been a mistake. The id can't tell the two apart, since it is the same profile either way;
  what differs is why it left the server, which only `takenLocalBy` records. So a device should drop its
  copy only when `takenLocalBy` names another device, and keep it when that is blank
  (`takenLocalElsewhere` in `session_bootstrap.dart`). A blank one can also be a real take-local from
  before the device was recorded; keeping a spare copy then is the safer mistake. Found by reading the
  code, so reproduce it in a test first.
