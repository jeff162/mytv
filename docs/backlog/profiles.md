# Profiles: Editor, Private Profiles and Guest Connections

How a profile looks, whether it syncs, how a device settles which server it is talking to, and what it
can do on a server that is not its home. The
use case behind most of it: someone who wants to run on their own device. There is a household server,
because that is where updates come from and how shows are shared with people in the house, but their
profile stays private on the device.

Settling the server, then the plan, are next in the
[work order](../flutter-parity.md#remaining-work). Guest connections are not scheduled.

## Where things stand

- **The profile editor is shared by Create and Edit** in both clients, with a live preview of the
  picture. Flutter's adds the **Private** switch. A profile is either a household profile, on the server
  and synced, or private, kept on the device with its data never sent; "Public" was rejected as the
  opposite word, because a household profile is visible only to the household. A household profile
  created while the server cannot be reached is not private but waiting to join, and joins by itself
  on the next sync that reaches the server; the chooser marks private and waiting profiles
  ([architecture](../architecture.md#local-first-sync-model)). A profile on the server shows Private
  off and cannot be changed: making it private reaches the household's other devices, each of which
  would be left with its own copy, so it is really "remove from server" and needs its own design, left
  out until there is a need. Its name and picture are synced like any other edit, so they can be
  changed offline. A device's copy kept after a reset stays a recovery state with its own banner.
- **Flutter deletes only a profile that is on this device alone.** The web deletes any profile. Deleting
  a server profile from a device needs its own design: when a profile disappears from the server, the
  devices that used it keep their data as a device-only copy rather than lose it, so this device would
  be left holding one too.

## Plan

1. **Household sends for private profiles.** A private profile is registered on the household server by
   identity only: id, name, initials and color, perhaps the device's name, and a private flag, with no
   shows, recommendations or friends. Other profiles can then pick it as a recipient, and it can send.
   The difference is accepting: a household profile's accept runs on the server, and what it creates
   reaches the device through sync, which a private profile does not have. Its device instead downloads
   the send, imports it with the share-code rules (`ShareImportService`), and then tells the server to
   delete the send; repeating it after a lost response is safe, because the import skips shows it
   already has. The server's "already has this" check (`recipientHasShow`) sees nothing of a private
   profile's lists, so the import's own skip is what catches those.

## Settling the server before use

A device should settle the server it has reached before anything else talks to it, and show it as
connected only then. Today "connected" means only that the saved address answered.

**Why.** The checks exist, but nothing waits for them. Loading the session (`_bootstrapFromServer`)
reads `/api/config` and refuses a different install id until the user agrees to switch, yet every other
path builds its own client from the saved address and calls the server whenever it likes:

- sync (`SyncOrchestrator._buildSyncClient`), including the automatic join of a profile waiting to
  join, which checks the install id itself as a stopgap;
- `main.dart`'s `_buildSyncClient` and `_withSyncClient`: the household inbox, household sends and
  their "already has it" check, and the full backup download;
- `SessionBootstrapService.createServerProfile`;
- `TmdbKeyProvisioningService`.

The suspected case, not yet reproduced: the saved address starts reaching a different server (one
restored from another system's backup), and the device stays offline and asks whether to switch. A sync
requested before the user answers goes to the new server, which does not have the profile and answers
"profile not found". The device then treats the profile as deleted on the server and makes it private
on the device, deciding the question before the user has. Other paths may reach a wrong or unsettled
server in other ways; a gate closes them all at once instead of one check per path.

**The shape.** One owner of the connection runs an opening negotiation and hands out server clients only
once it completes. Until then nothing reaches the server and the app shows it as not connected. The
negotiation settles:

- whether this is the server the device knows, or a different one (the switch question);
- whether this device is home or a guest ([Guest connections](#guest-connections));
- whether the server's state looks right, for example restored from an older or newer backup. Today the
  sync generations catch that per profile, inside a sync; some of it may belong here.

The join's own install id check goes once the join takes its client from the gate. Start with a test
that reproduces the suspected case above.

## Guest connections

Connecting to someone else's server for a visit: both sides know it is a guest, the host does not offer
you its profiles, you do not sync your profile to it, and your home server stays your server. Today
connecting to a different server asks to switch, and profiles the new server does not list become
private on the device, so a guest connection skips all of that. Whether a connection is a guest is
settled in the opening negotiation ([Settling the server](#settling-the-server-before-use)). What it allows:

- **Household sends** between your profile and the host's, accepted on the device as for private
  profiles. The guest is registered by identity the same way, marked so the host's household can see it
  is a visitor, perhaps with the device's name as a decoration.
- **The host's household sources**, only if the device has household sources turned on. A device using
  household sources keeps the server's copy of the list, so this needs no bookkeeping: while visiting it
  takes the host's list, and back home it discards it and loads the home server's list again, which
  household sources already does after a reset of the shared list. Three rules make that safe: a guest
  connection never pushes source changes; taking the host's list discards any source edits stored on
  the device that were not yet sent home; and source edits made while visiting are discarded rather
  than sent home.
- **Discarded on the way home.** The registration on the host, and anything taken from it, are
  temporary.

The iPhone web build cannot do this, because it can only talk to the server it was installed from;
friend share codes, which work offline between any two devices, remain the way to exchange shows there.

## Questions to settle

- **Household sources and private profiles.** Household source changes are logged on the server under
  the profile that made them, and the server refuses sync for a profile it does not know. A registered
  private profile is known but holds no data. Decide whether it may sync the household source list
  (shared by definition, so not private data) and how the server limits it to that.
- **How a device records that it is a guest**, and how the host lets one in: an invitation, a setting on
  the host, or a choice on the device that the host accepts.
- **First run.** A device's first start could ask whether this device's profile will be a household
  profile or private, which is the same choice as the editor's Private switch, with the storage risk
  said up front for a private profile on an iPhone
  ([laptop-provisioning.md](laptop-provisioning.md#questions-to-settle)).
