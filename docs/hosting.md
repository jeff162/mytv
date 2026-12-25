# Hosting

How the MyTV server is run, packaged and reached on a household's network, and the reasons for it. To
set up a server and devices, see [SETUP.md](SETUP.md); for building the packages, see
[DEVELOPMENT.md](DEVELOPMENT.md); for the rest of the system, see [architecture.md](architecture.md).

## Local App Hosting (Household Instance)

One server runs around the clock on a home network and serves everyone in the household. There is no
login ([Trust Model](architecture.md#trust-model)). It runs as one of:

- the [desktop app](#desktop-app-electron), on Windows and Mac, or a Linux desktop;
- a [headless Linux package](#headless-linux-server-packages), on a Linux machine or a Raspberry Pi;
- a git checkout, kept running by PM2 (`ecosystem.config.cjs`).

Devices find it by its `.local` name, `mytv.local` unless `MDNS_NAME` says otherwise
([Finding the server](sync.md#finding-the-server)).

### HTTPS through Caddy

The server listens only over plain HTTP. Caddy, on the same machine, gives the Flutter build an HTTPS
address, because a browser lets a web app open offline only when it came over HTTPS. The web app works
the same over both, so it has an HTTPS address only if the household sets `HTTPS_PORT`. A computer that
wants to install MyTV or open it offline installs the Flutter build, as a phone does.

A household's firewall therefore lets in two ports, `PORT` for the web app and `FLUTTER_WEB_HTTPS_PORT`
for Caddy, plus `HTTPS_PORT` if it is set.

- **Names and ports are settings.** They come from `.env` (defaults in `server/caddy.ts`) rather than a
  hand-written Caddyfile, because the names Caddy issues certificates for must be the ones devices are
  given, and a mismatch fails on the device with nothing on screen to say why. A malformed setting is an
  error rather than a fallback to the default, which would give devices the wrong address.
- **Each site answers on two names.** `<MDNS_NAME>.local` resolves on the home network with no DNS
  record. The name of the household's DNS record (`HTTPS_NAME`, by default `<MDNS_NAME>.home.arpa`) also
  resolves over a tailnet.
- **One generator.** `server/caddy.ts` writes the config both for the bundled Caddy and for a
  household's own, for which `--caddyfile` prints it (`npm run -s caddyfile` in a checkout).

### The bundled Caddy

The packages carry a Caddy, which the server runs as a child process (`server/bundledCaddy.ts`): it
starts Caddy, restarts it if it exits, and stops it with the server. If Caddy cannot run, the server
runs without HTTPS and the log says why.

- **When it runs.** Only when `MYTV_CADDY` says where Caddy is, which the packages set. A checkout runs
  none unasked, because starting Caddy opens ports to the network and creates a certificate authority.
  `RUN_BUNDLED_CADDY=false` turns it off, for a household whose own Caddy serves the printed config.
- **Its data is in a `caddy` folder beside the database**, so its certificate authority moves with the
  database. Devices trust that authority, so losing it means visiting every device
  ([below](#when-caddys-certificate-changes)). Caddy makes the authority's keys readable only by the
  server's user.
- **Its admin interface is private to the server's user**, a socket in its data folder. Whoever reaches a
  Caddy's admin interface can have it issue a certificate for any name from the authority devices trust.
  A socket of its own, rather than Caddy's default `localhost:2019`, also lets several installations on
  one machine each run theirs.
- **On Windows it has no admin interface**, because Node cannot reach Caddy's socket there and a loopback
  port would be open to every program and account on the machine. The server uses Caddy's data folder,
  its own settings and a saved process id instead.
- **One left running by a killed server** is stopped and replaced, once it is known to be this
  installation's: by its data folder, or on Windows by its process id and executable. Anything else
  answering on the admin socket keeps Caddy from starting.
- **The HTTPS ports are checked before Caddy starts.** Caddy opens them so that another Caddy running as
  the same user can share them, and the kernel then splits connections between the two. Devices would
  meet two authorities' certificates with no error anywhere.

### What devices are given, from Caddy

To set up a device, the server gives it the root certificate of Caddy's built-in authority and the
Flutter build's HTTPS address (`GET /api/https`, `server/caddyLink.ts`). It asks Caddy's admin interface
for both rather than reading `.env` or Caddy's files, because what Caddy is running is the truth: a
household's own Caddy may serve other names or another port. When no admin interface answers, the address
comes from the settings.

- **The certificate** is passed on only if it is a self-signed CA certificate, since devices are asked to
  trust it. When Caddy has no authority (it makes one when a site first uses `tls internal`), the apps
  offer no certificate.
- **The name in the address** is the DNS name when it resolves, on the server, to one of the server's own
  addresses, and the `.local` name otherwise. The server uses the household's DNS, as the phones do, and
  most routers from an internet provider cannot hold a DNS record. The apps don't mention the choice,
  because it follows from the household's network.

Three options on the server's command give the same answers without a browser, for a headless server or a
careful user (`npm run -s qr-code` and so on in a checkout):

- `--qr-code` prints the address as a QR code.
- `--certificate-fingerprint` prints the certificate's fingerprints.
- `--check-certificate` says whether a fingerprint copied from a device is the certificate's. This check
  is on the server and not in the apps, because a page served over the connection in question could
  announce a match whatever it was given.

### Setting up a device

A device meets these in order. The code's and the panel's text is the same in every client that shows
them (`shared/messages.json`, `shared/certificate-panel.json`).

1. **The QR code for setting up another device** holds the Flutter build's HTTPS address. Settings in
   both apps shows it as Set Up Another Device whenever the server gives an address. It is there on any
   device, not only the server's machine, so a headless server is reached from whatever computer is at
   hand and a phone already set up can set up the next. The desktop app's window shows it too, with the
   certificate's fingerprint: read on the server's own screen, away from the network, that is what a
   careful user compares with the one on the device.
2. **The browser's warning.** The device doesn't trust the certificate yet, so the user taps past the
   warning once.
3. **The install checklist** (`InstallChecklist`) is the Flutter build's first screen in a browser tab on
   the HTTPS address: install the certificate, close the browser and open the page again, then install
   MyTV and open it.
4. **The certificate panel** says how to install, trust and later remove the certificate on each kind of
   device. The checklist opens it, and Settings in both apps has it as Server Certificate.

#### Why a device is set up this way

- **The certificate comes before installing.** On an iPhone, MyTV installed first has a letter in place
  of its icon. It costs little else there: that install still opens offline and syncs. On Android, Chrome
  offers to install the app once the certificate is trusted and the page reloaded.
- **The browser's own warning is the check.** After the browser is closed and opened again, the warning
  is gone, which the user can see. No page can check this for them: once a warning has been tapped past,
  Chrome and Safari both let a page's `fetch` to that address succeed without the certificate being
  trusted.
- **Profile setup waits for the installed app**, because on an iPhone a Home Screen app has storage of
  its own, apart from Safari's, so a profile set up in the tab would not be in the app.
- **A device back for a new certificate follows the same checklist.** On an iPhone the tab can't see
  whether MyTV is installed, so the last step covers both cases. For the same reason the checklist shows
  even when the tab has a profile, which is most often an Android phone whose browser shares the
  installed app's storage.
- **Use MyTV in this browser instead** skips the checklist for someone who does not want to install. The
  choice is remembered on the device until Clear Device Data.
- **The download is Caddy's plain `.crt`**, which an iPhone installs and trusts as it is, so no Apple
  profile (`.mobileconfig`) is made.
- **Android before 12 needs the household's DNS record**, because Chrome there resolves no `.local`
  names (seen on Android 10).

#### Clear Device Data

Clear Device Data, in Manage Data, empties the local database, the device's TMDB key and the poster
cache. The web build then reloads. In a browser tab it also removes the service worker and its saved
files, so the reload is a first visit. The installed web app keeps those, since it could not open offline
without them. No web app can remove itself, so Manage Data says how to remove the app.

### When Caddy's certificate changes

Devices trust Caddy's root certificate, not the certificates it issues, so renewals change nothing on a
device. A new authority does: every installed app stops reaching the server, while still opening from its
saved files, so on the device it looks as if the server is off. It happens when Caddy's data is lost,
Caddy is reinstalled, the server moves to another machine without its data folder, or a household
switches between its own Caddy and the bundled one.

The server is the only place that can notice (`server/caddyRootChange.ts`). To the page, an untrusted
certificate looks exactly like a server that is down, and a request to an `http://` address is blocked as
mixed content.

- **Noticing.** The server remembers the first root fingerprint it sees and compares it from then on. A
  full Replace takes the backup's fingerprint
  ([backup formats](architecture.md#sharing--import-bundles)), because a fresh install restored from a
  backup has a new authority while the household's devices trust the old one.
- **Telling the user.** A change shows a notice in the desktop app's window and in the web app's
  Settings, and a warning in the log at each startup. Flutter's Settings has none, because a Flutter app
  that still reaches the server already trusts the new root or runs on the server's machine.
- **It stays until dismissed**, because each device has to be visited, which may take days, and the server
  can't tell when they all have the new certificate. Dismissing names the fingerprint the notice showed
  and is refused if Caddy's has changed again, so a second change is not dismissed unseen.
- **On the device**, the certificate panel says that this certificate replaces the previous one, and that
  an installed app works again once the new one is trusted, without a reinstall. That follows from trust
  living in the device's settings and is not yet checked on a device.
- **A hint in the installed app.** Settings' Sync and About's Reload app add to their "can't reach the
  server" message that the certificate may have changed (`withCertificateHint`). Only those two do,
  because they are where someone goes to find out why the app is not connecting; being offline is
  otherwise normal.

## Desktop App (Electron)

The desktop app is the server on Windows and Mac, and on a Linux desktop. It runs the same server as
every other install, inside Electron, with a small control window. MyTV itself opens in the user's
browser, as on any other device.

### Starting up

- **Fixed Port**: The app uses `PORT` and refuses to start if another program holds it, rather than
  picking a free one. A browser keeps a site's saved data under its address, so a server that moved to
  another port would look like a different server to every device, and two could swap ports and mix their
  data.
- **Config-Aware Instance Ownership**: The desktop app and the headless server take the same three locks
  before touching anything: the database's real path, the port and the mDNS name
  (`shared/instanceLock.ts`). Two instances must share none of them, even when the others differ. Each
  lock is a listener on a loopback port, which the system frees the moment the process ends, so it can't
  go stale as a pidfile can; the pidfile is only for the stop scripts. A second start brings the running
  app's window to the front.
- **Desktop Config Loading**: Settings come from the system environment, then `.env` in the data folder,
  then for a portable build one in the folder that holds `mytv-data`, then one in the folder the app was
  started from. The first to set a value wins. Where each install's data folder is, is under
  [What is stored where](architecture.md#what-is-stored-where).
- **The server is loaded last.** Server modules open the database as they load, so the main process
  imports the server dynamically, once the settings are in place. A static import of anything under
  `server/` would open `mytv.db` in the folder the app was started from
  (`server/tests/electronMain.test.ts` guards it).
- **Path Resolution**: The main process tells the server where the app's files are (`APP_ROOT_PATH`) and
  that it is packaged (`MYTV_ELECTRON_RUNTIME`). The server uses these to choose between the built
  `dist/` and Vite's dev server, because a packaged app can start without `NODE_ENV` and would otherwise
  try to load Vite, which it does not carry.

### The control window and tray

- **Server Hub**: The window shows the server's address, the data folder, the
  [QR code](#setting-up-a-device), settings and the log. Its page is sandboxed and reaches the main
  process only through the calls `electron/preload.cjs` names, so a mistake in how it shows a log line or
  a setting cannot run commands on the computer.
- **Settings Panel**: Edits the settings an end user is likely to change (`electron/desktopSettings.ts`),
  so a household never has to find a hidden file to add the TMDB key.
  - `.env` in the data folder stays the one place settings live. The panel rewrites only the lines it
    changed, so it and hand edits mix.
  - The TMDB settings apply when saved. The rest are read at startup, so the panel offers **Restart
    MyTV**.
  - A setting from the system environment wins over every file, so the panel shows it as fixed.
- **Tray icon** (Windows and macOS): Closing the window hides it and the server keeps running, because
  devices depend on it. The tray's menu opens MyTV or the window, switches travel mode and start at
  login, and shuts MyTV down. The icon carries a badge while other devices can connect. On Linux, closing
  the window quits, because tray support differs between desktops.
- **Start at login** (`electron/loginItem.ts`, Windows and macOS): Off unless the user turns it on.
  MyTV then starts in the tray, without its window. On macOS it is a LaunchAgent rather than Electron's
  login item, which can't pass the argument that marks a login start and depends on how the app is
  signed. An entry whose program no longer exists is pointed at the copy that is running, because the
  zip's folder or the Mac app may have moved.
- **Travel mode** (`MYTV_TRAVEL_MODE`, `shared/travelMode.ts`): For a laptop that runs the household's
  server and is taken away from home, where the lack of a login would let anyone on the network open the
  library.
  - The server listens on 127.0.0.1 alone, is not announced over mDNS, does not start the bundled Caddy,
    which would pass requests from the network on to it, and gives no address for setting up a device.
  - It is a switch on the window and in the tray rather than in Settings, because it changes as often as
    the laptop travels. Switching it restarts MyTV, so nothing has to stop or start announcing while the
    server runs.
  - The installer's firewall rules are not enough: they block a public network only when Windows has
    marked it public, and the portable build, macOS and Linux have none.

### Windows builds

- **Firewall rules from the installer** (`build/installer.nsh`): The installer allows MyTV and its Caddy
  on private networks and blocks them on public ones. Otherwise Windows asks about each program with
  defaults of its own, and the answer decides whether phones can reach the server. Adding a rule needs
  administrator rights, so the installer installs for all users; each user's data stays in their own
  profile. The portable build has no installer, so Windows asks there.
- **The Windows portable build is a zip**, made by `scripts/pack.js`. electron-builder's portable target
  is a self-extracting exe that deletes and unpacks the same temporary folder on every start. With MyTV
  running in the tray, starting it again would fail with "MyTV cannot be closed" and delete the running
  copy's files that are not held open.
  - The program is in a `mytv-bin` folder with the data beside it, so an upgrade replaces `mytv-bin`
    without touching the data or leaving old files behind.
  - `MyTV.exe` has to stay with its DLLs in `mytv-bin`, so MyTV writes a shortcut beside that folder at
    startup (`electron/portableShortcut.ts`). The zip can't carry one, because a shortcut holds an
    absolute path.
  - The zip holds the same program as the installer. MyTV knows it is portable because the installer's
    uninstaller is not beside it (`portableFolder` in `electron/main.ts`, which also covers the Linux
    AppImage).

### What the packages carry

- **Bundled Caddy**: Each desktop package carries Caddy for its own platform, so a household gets the
  HTTPS address with nothing to set up ([The bundled Caddy](#the-bundled-caddy)). A run from the
  repository starts none. Settings' Advanced tab turns it off.
- **Third-Party Notices**: Most licenses of what a package ships (MIT, BSD, ISC, Apache) require their
  notice to travel with every copy. Each desktop package carries `THIRD-PARTY-NOTICES.txt` and MyTV's
  license, both inside the app and beside Electron's own license files, where someone whose copy will not
  start can still read them.
  - The list is made from what ships: the packages that reached each Vite bundle, the server's production
    dependencies, and the Go modules in Caddy (`scripts/thirdPartyNotices.js`,
    `scripts/packageNotices.js`). A package with no license text, or one packed but not listed, fails the
    build, because nothing else would notice.
  - A package belongs in `dependencies` only if the server or the Electron main process loads it at
    runtime, because everything there is copied into the package and listed as server software.
    Browser-only packages are dev dependencies, since Vite bundles them into `dist/` either way.

## Headless Linux server packages

The server for Linux machines and Raspberry Pis without a desktop. Electron opens a Chromium window, so
it does not start without a desktop session, and on a 1 GB Pi 3 the browser costs memory the server does
not need. `npm run pack:server` (`scripts/packServer.js`) builds a `.deb` named `mytv-server` and a
plain tarball for other distributions, for x64 and arm64.

| | `.deb` | Tarball |
| --- | --- | --- |
| Program | `/usr/lib/mytv`, with `/usr/bin/mytv` | the unpacked folder |
| Runs as | a `mytv` system user the package creates | the user who printed the unit |
| Starts at boot | a unit the package installs and enables | the unit `--systemd-unit` prints |

Where each keeps its data and settings is under
[What is stored where](architecture.md#what-is-stored-where).

### What a package holds

Node, the server built as one file with its production `node_modules`, both web apps, Caddy, the `mytv`
command, and the licenses of all of it.

- **Node is bundled**, because distributions lag (Debian 12 ships Node 18) and the bundled one is the
  version that was tested. Its major should be the one CI tests with (`scripts/fetchNode.js`).
- **Caddy is bundled, not the distribution's**, at a pinned version (`scripts/fetchCaddy.js`). The
  distribution's `caddy` package starts its own service reading `/etc/caddy/Caddyfile`, so configuring it
  would mean writing into another package's config, at whatever version the distribution carries.
- **Addresses always carry a port.** Every other HTTPS service on the machine wants 443, and moving MyTV
  off it later would strand every install, since an install belongs to the address it was made from.
  Ports above 1024 also let Caddy run as the server's user rather than as a systemd service of its own.
- **Either architecture builds on any Linux machine.** Native binaries are fetched or picked for the
  target, and one for the build machine fails the build, so a new native dependency has to be handled in
  `copyNodeModules`. better-sqlite3 has no 32-bit ARM binary, so a Pi needs 64-bit Raspberry Pi OS.

### The `mytv` command

- **It chooses the data folder and settings file** by where it runs from: `/usr/lib/mytv` is the `.deb`'s,
  and anywhere else uses the home folder. So the service and a `mytv --caddyfile` typed in a shell read
  the same settings. It starts the server in the data folder, so relative paths in the settings are read
  from there.
- **`mytv` on its own shows its usage;** `mytv --server` starts the server. An option it does not know is
  refused, because ignoring a typo would start a second server (`server/commandLine.ts`).
- **`--systemd-unit`** (`server/systemdUnit.ts`) prints a unit that starts the server at boot and
  restarts it after a crash. It is printed rather than shipped as a file to edit, because the
  installation already knows every value in it. Installing it needs root, which the server's user should
  not have.

### The `.deb`

- **Its settings belong to root** (`root:mytv 0640`), so the service cannot rewrite its own settings, and
  other users can't read the API keys in them. Reading them takes `sudo mytv --caddyfile`.
- **Its service is sandboxed.** The system is read-only to it apart from `/var/lib/mytv`, home folders and
  devices are hidden, and it can gain no privileges, so a flaw in the server or a library reaches no more
  than MyTV's data. A `DB_NAME` or `CACHE_DIR` elsewhere can't be written unless a drop-in
  (`systemctl edit mytv`) adds it to `ReadWritePaths`.
- **Only the `mytv` user starts the server**, because started by hand as anyone else it would leave files
  the service cannot open.
- **Installing, upgrading and purging respect the household's choices.** An upgrade leaves the settings
  file alone and a disabled service disabled. Purging keeps `/var/lib/mytv`, because it holds the
  household's database and the certificate authority every device trusts, and nothing could bring those
  back.
- **It conflicts with the desktop `.deb`** (`mytv`), which also runs a server and links `/usr/bin/mytv`.

### The tarball

- **It keeps everything in one folder outside the unpacked one**, so upgrading is replacing the unpacked
  folder, and backing up or moving an install is copying one folder.
- **Its unit is not sandboxed**, because it runs wherever its user installed it and keeps data wherever
  its settings say, which is theirs to harden.

**PM2 (`ecosystem.config.cjs`) stays for git checkouts,** which have Node and npm. A package needs nothing
installed first, which PM2, itself an npm package, would undo.
