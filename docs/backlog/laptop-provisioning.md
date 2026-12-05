# Setting Up a Household From a Laptop

A household does not have to run an always-on server. It needs a laptop or other computer to set up
its devices: it installs the Windows or Mac desktop package with Caddy for HTTPS, and each phone or
tablet installs the Flutter web build from it. The laptop is still the household server, just one that
is often off. That fits the sync model as it is: installed apps work offline and sync when they can
reach the server ([ADR-009](../decisions.md)).

This is the Windows and Mac household setup in [ADR-023](../decisions.md), whether the computer is a
laptop or one that stays on. The headless Linux equivalent is built
([architecture.md](../architecture.md#headless-linux-server-packages)).

Bundling Caddy is scheduled as part of the HTTPS work, in the order in
[https-setup.md → Build order](https-setup.md#build-order). The rest came up while deciding to keep the
native builds and is not scheduled: the questions below need a design discussion before it is built.

## What it needs

- **The desktop package serves the web build.** The desktop package is the Electron one
  (`npm run pack:mac` / `pack:win`). Flutter has no macOS target. The packages carry the Flutter web
  build and the server serves it on its own port ([architecture](../architecture.md#flutter-web-build)),
  bound to the laptop itself, so phones reach it only through HTTPS.
- **The desktop package provides HTTPS by bundling Caddy.** An installed web app opens offline only
  from a secure address ([https-setup.md](https-setup.md)). Electron cannot load Caddy as a library, but
  it can ship the `caddy` binary for its platform (one static file, Apache-2.0), and the server runs
  it as a child process with the code the headless Linux packages use
  ([architecture.md](../architecture.md#local-app-hosting-household-instance)): the config comes from
  the server's Caddyfile generator, from the same `.env` settings `--caddyfile` uses, so the desktop and
  headless setups cannot drift apart.
  - **Packaged builds run it by default.** electron-builder puts the platform's binary in the app's
    resources (from `npm run fetch:caddy`), and the main process sets `MYTV_CADDY` to it before
    loading the server, so a household gets HTTPS with nothing to set up. That is decided the way the
    Flutter web build is found, by `MYTV_ELECTRON_RUNTIME === "packaged"`.
  - **A development run (`npx electron` from the repository) does not,** as `npm run dev` does not:
    starting Caddy opens ports to the network and creates a certificate authority, which nobody
    should get unasked. Setting `MYTV_CADDY` runs it there too.
  - **A `MYTV_CADDY` from the system environment wins,** as every system setting does over the app's
    own.
  - **`RUN_BUNDLED_CADDY=false` turns it off,** for a household whose own Caddy serves MyTV; the
    Settings panel's Advanced tab offers it (`DESKTOP_SETTINGS`), applied on restart.

  To settle when it is built:
  - Caddy's `tls internal` tries to add its root certificate to the machine's trust store on first run,
    which needs administrator rights. The phones are what need to trust it, not the laptop, so the
    bundled config sets `skip_install_trust`; check that it does what it should on Windows and Mac.
  - Windows asks the user to allow Caddy through the firewall the first time it listens.
  - The bundled Caddy's admin interface is a socket file in its data folder
    ([architecture.md](../architecture.md#local-app-hosting-household-instance)). Check that Caddy and
    Node both use one on Windows; if not, a localhost port derived from the installation's own ports
    would do.
  - Caddy's license and those of the Go modules compiled into it are owed with the package
    ([architecture.md](../architecture.md#desktop-app-electron)). They are in
    `scripts/caddy-notices.txt` (`npm run gen:caddy-notices`), to be folded into the package's
    notices by `scripts/packageNotices.js`.

## Questions to settle

- **The address must not change.** The browser keeps an installed web app's database under the address
  it was installed from, and the web build cannot switch servers (Change Manually is native-only). A
  raw IP address changes when DHCP hands out a new one; a name does not. Two names work: a `home.arpa` name
  with a DNS record, which also works over a tailnet and is the owner's preference, and the laptop's
  own `.local` name, which it announces over mDNS. `.local` has been tested on an iPad and in a
  Chromium browser; Caddy's certificate for it on an iPhone is still to be confirmed.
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
  starts with that data. The phone keeps no copy elsewhere, and on iPhone the browser may clear its
  storage when space runs low unless it grants persistent storage, which it does not have to; then the
  phone's data is lost with nothing to restore it from but a backup export. So it is not really a
  viable way to run on iPhone, and that should shape the design. A [private profile](profiles.md) is
  this case made deliberate: possibly a first-run question about how the
  device will be used, so a phone that will not sync is told the risk up front rather than through
  the Settings note (`StorageRiskPage`) after the fact. How the initial data reaches the phone, and
  whether that makes it a synced device for a moment, is part of the same discussion.
