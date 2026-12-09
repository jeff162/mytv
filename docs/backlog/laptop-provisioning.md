# Setting Up a Household From a Laptop

A household does not have to run an always-on server. It needs a laptop or other computer to set up
its devices: it installs the Windows or Mac desktop package with Caddy for HTTPS, and each phone or
tablet installs the Flutter web build from it. The laptop is still the household server, just one that
is often off. That fits the sync model as it is: installed apps work offline and sync when they can
reach the server ([ADR-009](../decisions.md)).

This is the Windows and Mac household setup in [ADR-023](../decisions.md), whether the computer is a
laptop or one that stays on. The headless Linux equivalent is built
([architecture.md](../architecture.md#headless-linux-server-packages)).

The bundled Caddy is checked on Windows and Mac ([below](#what-it-needs)). The rest came up while
deciding to keep the native builds and is not scheduled: the questions below need a design discussion
before it is built.

## What it needs

- **The desktop package serves the web build.** The desktop package is the Electron one
  (`npm run pack:mac` / `pack:win`). Flutter has no macOS target. The packages carry the Flutter web
  build and the server serves it on its own port ([architecture](../architecture.md#flutter-web-build)),
  bound to the laptop itself, so phones reach it only through HTTPS.
- **The desktop package provides HTTPS by bundling Caddy**, which the server runs with the code the
  headless Linux packages use ([architecture.md](../architecture.md#desktop-app-electron)). Checked on
  Windows and Mac:
  - Caddy's `tls internal` tries to add its root certificate to the machine's trust store on first run,
    which needs administrator rights. The phones are what need to trust it, not the laptop, so the
    bundled config sets `skip_install_trust`, and no prompt appears.
  - Windows asks twice the first time, once for MyTV and once for Caddy, whether to allow them on the
    network. Allowing Private networks is enough, provided the home network is set to Private, and
    phones then reach both. The answers hold when the app is started again. The installer now adds
    these rules itself ([architecture.md](../architecture.md#desktop-app-electron)), so only the
    portable build asks.
  - The bundled Caddy has no admin interface on Windows (`admin off`); it starts with the app and stops
    when the app quits.

  - On a Mac, macOS also asks twice the first time, with different questions: whether MyTV may find
    and connect to devices on the local network, which announcing its `.local` name needs, and, with
    the firewall on, whether Caddy may accept incoming connections. Both need Allow, or phones cannot
    find MyTV by name or reach the HTTPS address; the user guide says so. The bundled Caddy starts with
    the app and stops when it quits. An Android phone reached the app from the desktop app's QR code,
    tapping past the certificate warning as [setting up a device](../architecture.md#local-app-hosting-household-instance)
    expects.

## Questions to settle

- **The address must not change.** The browser keeps an installed web app's database under the address
  it was installed from, and the web build cannot switch servers (Change Manually is native-only). A
  raw IP address changes when DHCP hands out a new one; a name does not. Two names work: a `home.arpa`
  name with a DNS record, which also works over a tailnet, so one install works at home and away, and
  the laptop's own `.local` name, which it announces over mDNS. `.local` works, with Caddy's
  certificate for it, on an iPhone, an iPad, an Android phone and in a Chromium browser.
- **Replacing the laptop under a new name strands every install.** Keeping the same name avoids it.
  Installing again from a new address makes a new device with an empty database, and its data comes
  back only through the new server (a backup restore, or a profile that synced) or an export. Decide what moving to a new laptop looks like.
- **A device's first save.** What an install's relationship is with the server it came from and that
  server's profiles: which profile it opens to, and whether it creates or picks one. Whether it starts
  opted in to household sources is already a question in
  [flutter-web.md](flutter-web.md#smaller-gaps).
- **The laptop holds the canonical copy.** Its database is the household's server copy, on a machine
  that is easier to lose than a dedicated server, so its backups matter more.
- **Preloading shows.** The household may enter shows in the browser on the laptop before setting up
  devices, since that is easier there. A separate discussion.
- **A phone that never syncs.** Some phones may want to run on their own and use the server only to
  install the app, perhaps after the profile was set up in a browser (shows, sources) so the phone
  starts with that data. The phone then holds the only copy, so losing the phone loses the data unless
  it was exported. Whether the browser keeps the storage is less clear: the app asks it to, Safari is
  expected to agree for a Home Screen app, and a phone that never runs short of space should be fine,
  but one that keeps running out may lose it. So the risk is said once, plainly, where the choice is
  made: the Local to device note in the profile editor says the profile is kept on this device only and
  points to Export Data, and Settings' Keeping Your Data note (`StorageRiskPage`) appears only if the
  browser refused. Nothing more is asked at first run. How the initial data reaches the phone, and
  whether that makes it a synced device for a moment, is part of the same discussion.
