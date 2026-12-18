# Profiles: Editor and Private Profiles

How a profile looks, whether it syncs, and how a device settles which server it is talking to. The
use case behind most of it: someone who wants to run on their own device. There is a household server,
because that is where updates come from and how shows are shared with people in the house, but their
profile stays private on the device. Visiting another household's server is a separate project,
[guest-connections.md](guest-connections.md).

Making a server profile Local to device is settled and in the [work order](README.md#work-order); what else is left is the open questions at the end.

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
  ([architecture](../architecture.md#local-first-sync-model)). A profile on the server shows Sync with
  server and cannot be changed: making it private reaches the household's other devices, each of which
  would be left with its own copy, so it is really "remove from server", part of
  [removing a profile from the server](#questions-to-settle). Its name and picture are synced like any other edit, so they can be
  changed offline. A device's copy kept after a reset stays a recovery state with its own banner.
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

- **Household sources and private profiles.** The household list syncs as its own log, but a request
  for it acts as a profile that uses the list, and the server refuses sync for a profile it does not
  have. A private profile is registered by identity, not as a profile, so it is refused too. Decide whether it may sync the household source list
  (shared by definition, so not private data) and how the server limits it to that. This waits on a
  clearer picture of the use case for device-only profiles; until then one keeps its own source list
  on the device.
- **Removing a profile from the server.** Two things need the server to know which devices use a
  profile, which it does not track today: deleting a server profile from a device, offered only once no
  other device uses it or with a warning naming the ones that do; and Add Profile showing which devices
  already use each profile, which would help pick the right one of two with the same name.

  Making a server profile Local to device, which is removing it from the server and keeping it here,
  is settled and can be built. Only the device that created the profile may do it: the server already
  records that device on the profile (`originKind`, `originDeviceId`), the option stays greyed out on
  every other device, and a profile made in the web app is never taken local, because no device has
  a copy to fall back to. A device that is reset or replaced gets a new id, so its profiles stay on
  the server. The server records the profile as taken local by its device rather than just gone, so
  the other devices that added it drop their copy instead of keeping it as private, which they do for
  a profile that disappears, in case that was a mistake. A warning naming those devices would help
  but is not required, so this does not wait for the tracking above. Changes one of those devices
  had not yet sent are dropped with its copy, as when a profile is removed from a device.
