# Profiles: Editor and Private Profiles

How a profile looks, whether it syncs, and how a device settles which server it is talking to. The
use case behind most of it: someone who wants to run on their own device. There is a household server,
because that is where updates come from and how shows are shared with people in the house, but their
profile stays private on the device. Visiting another household's server is a separate project,
[guest-connections.md](guest-connections.md).

Nothing here is scheduled; what is left is the open questions at the end.

## Where things stand

- **The profile editor is shared by Create and Edit** in both clients, with a live preview of the
  picture. Flutter's adds the **Device only** switch. A profile is either a household profile, on the server
  and synced, or private, kept on the device with its data never sent (only its identity is
  registered, for household sends; see below); "Public" was rejected as the
  opposite word, because a household profile is visible only to the household. The code and API call
  it private, but the UI says "Device only": "Private" suggests hidden from the household, which it is
  not once it can take household sends, and "Local" is jargon that the code already uses for every
  profile a device holds. What sets it apart is that it lives on one device, so the label says that. A household profile
  created while the server cannot be reached is not private but waiting to join, and joins by itself
  on the next sync that reaches the server; the chooser marks private and waiting profiles
  ([architecture](../architecture.md#local-first-sync-model)). A profile on the server shows Device only
  off and cannot be changed: making it private reaches the household's other devices, each of which
  would be left with its own copy, so it is really "remove from server" and needs its own design, left
  out until there is a need. Its name and picture are synced like any other edit, so they can be
  changed offline. A device's copy kept after a reset stays a recovery state with its own banner.
- **Private profiles take part in household sends.** Each is registered on the server by identity
  (name, picture and the device's name), so the household can send to it and it can send, and it
  accepts a send on its device with the share-code rules
  ([architecture](../architecture.md#sharing--import-bundles)). The web lists the registrations under
  the profile picker, so one whose device is gone can be removed.
- **Flutter deletes only a profile that is on this device alone.** The web deletes any profile. Deleting
  a server profile from a device needs its own design: when a profile disappears from the server, the
  devices that used it keep their data as a device-only copy rather than lose it, so this device would
  be left holding one too.

## Settling the server

Every request to the server takes its address from one gate, which settles the server first: whether
this is the server the device knows or a different one, the switch question
([architecture](../architecture.md#cross-system-backup-warnings)). Two more questions belong in the same
opening negotiation when they are built:

- whether this device is home or a guest ([guest-connections.md](guest-connections.md#joining-as-a-guest));
- whether the server's state looks right, for example restored from an older or newer backup. Today the
  sync generations catch that per profile, inside a sync; some of it may belong here.

## Questions to settle

- **Household sources and private profiles.** Household source changes are logged on the server under
  the profile that made them, and the server refuses sync for a profile it does not have. A private
  profile is registered by identity, not as a profile, so it is refused too. Decide whether it may sync the household source list
  (shared by definition, so not private data) and how the server limits it to that.
- **Which server profiles a device lists.** Today a device's profile chooser lists every profile on the
  server, though only a profile someone picks has its data on the device, and only the active one
  syncs. A device usually belongs to one person, so it could list only its own profiles, with adding a
  household profile to the device an explicit step that lists what the server has; a shared device,
  such as a TV, would take that step for each person. Since profiles not picked hold nothing on the
  device, listing them all may not matter much; worth looking at before it is built.
- **First run.** A device's first start could ask whether this device's profile will be a household
  profile or private, which is the same choice as the editor's Device only switch, with the storage risk
  said up front for a private profile on an iPhone
  ([laptop-provisioning.md](laptop-provisioning.md#questions-to-settle)).
