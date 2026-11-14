# Setting Up a Household From a Laptop

A household does not have to run an always-on server. It needs a laptop or other computer to set up
its devices: it installs the Windows or Mac desktop package with Caddy for HTTPS, and each phone or
tablet installs the Flutter web build from it. The laptop is still the household server, just one that
is often off. That fits the sync model as it is: installed apps work offline and sync when they can
reach the server ([ADR-009](../decisions.md)).

Not scheduled. It came up while deciding to keep the native builds, and the questions below need a
design discussion before any of it is built.

## What it needs

- **The desktop package serves the web build over HTTPS.** The desktop package is the Electron one
  (`npm run pack:mac` / `pack:win`). Flutter has no macOS target. Today the package carries the server
  and the React app, but not the Flutter web build or Caddy. This answers the question in
  [flutter-web.md](flutter-web.md#serve-it-from-the-household-server) of whether the Electron package
  carries the built files: in this setup it must, and it must provide HTTPS too, because an installed
  web app opens offline only from a secure address ([https-setup.md](https-setup.md)).

## Questions to settle

- **The address is permanent.** The browser keeps an installed web app's database under the address it
  was installed from, and the web build cannot switch servers (Change Manually is native-only). So the
  laptop's address must not change. A raw IP address changes when DHCP hands out a new one. A
  `home.arpa` name needs a DNS record on the router, which is a lot to ask of this household. A `.local`
  name, which the laptop announces itself, might avoid both. Whether Caddy's certificate and iOS's
  handling of `.local` work together for this is untested and needs a test on a phone.
- **Retiring the laptop strands every install.** Installing again from a new address makes a new device
  with an empty database, and its data comes back only through the new server (a backup restore, or a
  profile that synced) or an export. Decide what moving to a new laptop looks like.
- **A device's first save.** What an install's relationship is with the server it came from and that
  server's profiles: which profile it opens to, and whether it creates or picks one. Whether it starts
  opted in to household sources is already a question in
  [flutter-web.md](flutter-web.md#smaller-gaps).
- **The laptop holds the canonical copy.** Its database is the household's server copy, on a machine
  that is easier to lose than a dedicated server, so its backups matter more.
- **Preloading shows.** The household may enter shows in the browser on the laptop before setting up
  devices, since that is easier there. A separate discussion.
