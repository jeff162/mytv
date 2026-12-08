# Profiles: Editor and Private Profiles

How a profile looks, whether it syncs, and how a device settles which server it is talking to. The
use case behind most of it: someone who wants to run on their own device. There is a household server,
because that is where updates come from and how shows are shared with people in the house, but their
profile stays private on the device. Visiting another household's server is a separate project,
[guest-connections.md](guest-connections.md).

Nothing here is scheduled. What is left is [the profiles a device holds](#the-profiles-a-device-holds), which
is settled but not built, and the open questions at the end.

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
  would be left with its own copy, so it is really "remove from server", part of
  [removing a profile from the server](#questions-to-settle). Its name and picture are synced like any other edit, so they can be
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

## The profiles a device holds

Settled, not built. A device lists its own profiles, not every profile on the server, so switching
profiles is switching between the people who use this device. Today the chooser lists every server
profile, though only one someone picks has data on the device.

- **The chooser lists this device's profiles**: the server profiles added to it, and its Device only and
  waiting profiles. The device keeps the list of server profiles added to it.
- **First run stays as it is.** After the device is named, the screen lists the server's profiles beside
  Create Profile. Picking one adds it to the device, and so does creating one. The Device only switch is
  on Create Profile, so first run asks nothing more.
- **Add Profile → Connect to existing profile** lists the server profiles not yet on this device. A shared
  device, such as a TV, adds each person's this way.
- **Remove** in the profile editor deletes a Device only or waiting profile, as Delete does today. For a
  server profile it takes the profile off this device and deletes this device's copy of its data; the
  server and other devices keep theirs. Changes not yet sent are sent first when the server can be
  reached, and dropped when it cannot.
- **Removing the active profile** returns to the chooser, or to the first-run screen if it was the
  device's only profile.
- **Devices set up before this** keep the server profiles they have used, the active one or one with data
  here (`_usedHere` in `session_bootstrap.dart`). The rest leave the chooser and can be added back.
- **Unchanged:** the web app (React) lists every profile, being the server's own page; a send lists the
  whole household; deleting a profile from the server stays in the web app.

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
- **Removing a profile from the server.** Three things that need the server to know which devices use a
  profile, which it does not track today: deleting a server profile from a device, offered only once no
  other device uses it or with a warning naming the ones that do; turning Device only on for a server
  profile, which is removing it from the server and keeping it here; and Add Profile showing which
  devices already use each profile, which would help pick the right one of two with the same name.
