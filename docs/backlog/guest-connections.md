# Guest Connections

Connecting to someone else's household server for a visit: both sides know it is a guest, the host does
not offer you its profiles, you do not sync your profile to it, and your home server stays your server.
Not scheduled.

## Depends on a native app

A guest connection means talking to a server other than your home one, which only a native build can
do. The iPhone client is the Flutter web build, installed from the household server's page, and a web
build can only talk to the server it was served from. Friend share codes, which work offline between
any two devices, remain the way to exchange shows there.

Which native builds will be deployed is not settled. Windows, Linux and macOS are the likely ones, and
even there a computer may just use the web page, depending on whether it runs its own server or is
part of a household's. Native iOS and Android have problems that may or may not be overcome. So this
waits until a native build that travels is in real use.

## One home, guest everywhere else

A profile has one home server, the one it syncs with. Switching servers is moving house: one-way and
rare, and profiles the new server does not list stay on the device as private
([architecture](../architecture.md#local-first-sync-model)). Going back and forth between two servers
is not supported, because a profile's data would have two servers to sync with. A guest connection
exists so that a device never has to switch for a visit: nothing of the profile syncs to the host, and
only sends cross.

Someone who really lives in two households, such as a child with two homes, has one home server and
visits the other, or keeps a separate profile on each. The difference they do need, which services
they have at each place, is a profile's source sets ([misc.md](misc.md#source-sets-per-location)), not
a second home.

## What it allows

- **Household sends** between your profile and the host's, accepted on the device as for private
  profiles ([profiles.md](profiles.md#where-things-stand)). The guest is registered on the host by identity the same
  way, marked so the host's household can see it is a visitor, perhaps with the device's name as a
  decoration. Sends carry their shows (title, TMDB id, service, poster) rather than show ids, because
  show ids belong to one server's profiles; matching by TMDB id, and by title for shows without one,
  works across servers.
- **The host's household sources**, only if the device has household sources turned on. A device using
  household sources keeps the server's copy of the list, so this needs no bookkeeping: while visiting it
  takes the host's list, and back home it discards it and loads the home server's list again, which
  household sources already does after a reset of the shared list. Three rules make that safe: a guest
  connection never pushes source changes; taking the host's list discards any source edits stored on
  the device that were not yet sent home; and source edits made while visiting are discarded rather
  than sent home.
- **Discarded on the way home.** The registration on the host, and anything taken from it, are
  temporary.

## Joining as a guest

Whether a connection is a guest is settled in the opening exchange with the server, where the device
already settles which server it has reached ([profiles.md](profiles.md#settling-the-server)). The
question belongs where a native device meets a server: entering an address, or picking a server that
discovery found. It asks whether to join this household or visit it as a guest.

## Questions to settle

- **Whether the host approves a guest.** The household server has no logins (ADR-011), and anyone on
  its network can call its endpoints, so approval cannot keep anyone out; it can only prevent mistakes.
  The mistake worth preventing is a visitor appearing in the household's recipient lists unannounced,
  so the host could be asked ("Sid's phone wants to visit") by an existing profile. Members joining
  their own household need no approval.
- **How a device records that it is a guest**, and how long a guest registration lasts on the host if
  the device never says it has gone home.
