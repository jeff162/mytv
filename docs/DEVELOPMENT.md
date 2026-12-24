# MyTV Development Guide

> **Note:** This describes how to set up a development environment. To run the app without setting up a build environment, download the latest release and follow the [Setting Up MyTV](./SETUP.md).

## Prerequisites

- Node.js (v22.12+)
- A TMDB key from [https://www.themoviedb.org/](https://www.themoviedb.org/).
- A machine to run the server.

MyTV uses `better-sqlite3`, a native module. On Linux and Raspberry Pi, `build-essential` may need to be
installed if pre-built binaries aren't available for the architecture.

### Tech Stack

- **Frontend**: React 19, Tailwind CSS 4, Motion (Animations), Lucide Icons.
- **Backend**: Node.js (Express), SQLite (`better-sqlite3`).

## Local Setup

1. Clone the repository.
2. Install dependencies:

   ```bash
   npm install
   ```

3. Create a `.env` file based on `.env.example`:

   ```env
   # Best choice for Show Search, Release Dates, and current service detection
   TMDB_API_KEY="[from https://www.themoviedb.org/]"

   # Optional: Region used for TMDB watch-provider suggestions
   TMDB_WATCH_REGION=US
   ```

   When adding a new server environment variable, add it to `.env.example`
   too, because that file is how a new setup discovers which settings exist.

4. If you plan to commit changes, create `notes/personal-data-terms.txt`. It
   lists your own names, email addresses and other details to keep out of
   commits, one per line. It can be empty, but commits fail without it (see
   [Verify changes](#verify-changes)).

### Getting a TMDB API Key

1. Sign up for an account at [The Movie Database (TMDB)](https://www.themoviedb.org/).
2. Go to Account Settings > API.
3. Request an API Key (Developer).
4. Fill out the application form.
5. Copy the "API Key (v3 auth)" to the `.env` file.

## Running in Development

To start the app with hot-reloading:

```bash
npm run dev
```

The app will be available at `http://localhost:3000`.

## Building the Desktop App (Electron)

MyTV uses Electron to package a standalone executable.

The package carries the Flutter web build from `clients/flutter/build/web`, which packing does not
build: run `npm run build:flutter-web` first if the Flutter code changed (see [Web build](#web-build)).
To build standalone packages for your operating system:

- **macOS**: `npm run pack:mac`
- **Windows**: `npm run pack:win`
- **Linux**: `npm run pack:linux`

Built executables will be located in the `release/` directory.

> **Note**: Because MyTV uses a native database driver (`better-sqlite3`), you can cross-build arm64 and x64 for Linux, but Windows and macOS need to be built on the respective platforms. For Windows, that means a checkout on Windows itself (`npm install`, then `npm run pack:win`), not WSL.
> **Runtime Note**: Packaged Electron builds do not rely on ambient `NODE_ENV`. The launcher sets `APP_ROOT_PATH` and `MYTV_ELECTRON_RUNTIME` before importing `server.ts`, and the server uses those values to force static `dist/` serving instead of trying to start Vite middleware from inside the packaged app.

### Pack options and the Flutter check

The `pack:*` commands run `scripts/pack.js`, and they take various options after a trailing `--`
(`npm run pack:win -- --skip-build`). An invalid option (for example `--help`) displays the list of valid options.

- `--skip-build`: package what is already built from `npm run build` (`dist/`, `dist-electron/`, `dist-server/`, or the
  Flutter web build for `pack:flutter-web`) without building it again.
- `--allow-stale-flutter-web`: pack the Flutter web build even if it is behind the code.
- `--arch x64|arm64`: `pack:server` only.

Before building anything, packing checks the Flutter web build against the code
(`scripts/flutterWebBuildCheck.js`), because a stale one runs and looks fine, and the missing change
goes unnoticed until a phone has it. The build's `build.json` names the commit it was built from, and
the build is stale when a later commit, or an uncommitted edit made after the build, changed
`clients/flutter`'s `lib`, `web`, `assets` or pubspec files, or when the commit cannot be found in this
branch's history or the build names none. (`pack:flutter-web` without `--skip-build` builds it fresh,
so it is not checked.) A stale build stops the pack, with the command to rebuild and the one to pack anyway;
a missing build always stops it. Packing on a machine that cannot build Flutter, with a tarball
packed elsewhere from an earlier commit, is the case `--allow-stale-flutter-web` is for.

### Trying the desktop app without packaging

```bash
npx vite build
env -u ELECTRON_RUN_AS_NODE npx electron /path/to/mytv
```

`vite build` writes `dist/` and `dist-electron/`, and Electron runs them directly. Unsetting
`ELECTRON_RUN_AS_NODE` matters in VS Code's terminal, which sets it and makes Electron run as plain
Node. The app keeps its data in a separate data folder (`~/.config/mytv` in a development run), but it
also reads a `.env` from the folder it is started in: started from the repository, the repository's
`.env` applies, including any `DB_NAME`. Start it from another folder to keep it apart from the
development database.

## Bundled Caddy

The packages carry Caddy, and the server runs it to give phones their HTTPS address
([architecture](architecture.md#local-app-hosting-household-instance)). A checkout runs it only when
told where it is:

```bash
npm run fetch:caddy                                   # into build/caddy/<platform>-<arch>/
MYTV_CADDY=build/caddy/linux-x64/caddy npm run dev
```

The server writes the config into a `caddy` folder beside the database, where Caddy also keeps its
certificate authority and its admin socket, so use a throwaway `DB_NAME` to keep a test authority apart
from a real one. A socket's path is limited to about 100 bytes, so that folder needs a short path (the
session scratchpad is too long). Give a second server different HTTPS ports: one already in use stops
Caddy from starting.

`HTTPS_PORT` in `.env` gives the web app (React) an HTTPS site as well, which Caddy serves on both names
like the Flutter build's. It is left out of the user docs: the web app works the same over HTTP and HTTPS,
since it has no service worker, so HTTPS changes only the transport. It matters only for the bundled
Caddy, whose config MyTV writes; a household editing its own Caddyfile can add the site itself.

The version is pinned in `scripts/fetchCaddy.js`, with each download's checksum. After changing it, run
`npm run gen:caddy-notices` and commit `scripts/caddy-notices.txt`, the licenses of the Go modules
compiled into Caddy; fetching refuses a version without them.

## Building the Linux Server Packages

The headless server for Linux and a Raspberry Pi, with no Electron
([architecture.md](architecture.md#headless-linux-server-packages)), as a tarball and a `.deb`:

```bash
npm run pack:server                        # x64 and arm64
npm run pack:server -- --arch arm64        # only one, such as a Raspberry Pi's
npm run pack:server -- --skip-build        # package dist/ and dist-server/ as they are
```

It needs the Flutter web build in `clients/flutter/build/web` (`npm run build:flutter-web` first when the
Flutter app has changed, since this does not build it; see
[Pack options and the Flutter check](#pack-options-and-the-flutter-check)), and `dpkg-deb` and `readelf`, and writes the
packages to `release/`. Node and Caddy are fetched for the target into `build/`. Node's version is
pinned in `scripts/fetchNode.js`, with each download's checksum; keep its major the one CI tests with.

To try the tarball without touching your own data, unpack it and point it at a throwaway data folder
whose `.env` sets ports nothing else is using (and a short path, for Caddy's socket):

```bash
tar -xzf release/mytv-server-<version>-linux-x64.tar.gz -C /tmp
MYTV_DATA_DIR=/tmp/mytv-test /tmp/mytv-server-<version>-linux-x64/bin/mytv --server
```

## Testing Production Build

To test the production web build locally without Electron:

1. `npm run build`
2. `npm start`

## Running a Server From a Checkout

The release packages are the usual way to run a server. A checkout can run one too, built
as in [Testing Production Build](#testing-production-build). Ensure the process has write permissions
for `mytv.db` and the `cache/` folder.

### PM2 (Recommended for 24/7 Hosting)

[PM2](https://pm2.keymetrics.io/) is recommended for a local production instance run from a git checkout, to keep the app running and restart it on boot. On Linux and Raspberry Pi, the [server package](./SETUP.md#linux-server-deb) does this without Node or PM2.

1. Install PM2: `npm install -g pm2`
2. Start the app: `pm2 start ecosystem.config.cjs`
3. Ensure it starts at boot: `pm2 startup && pm2 save`

### The Phone App (Flutter Web Build)

On iPhone and Android the installed app is the Flutter client's web build. The MyTV server serves it on a separate port from the React web app (`FLUTTER_WEB_PORT`, 3003 by default; the React app is on `PORT`, 3000). The server serves it whenever it finds a build, and the desktop app has one built in.

- **Getting the build:** The release packages have it built in. From a checkout, `npm run build:flutter-web` builds it in place, which needs Flutter installed. A Raspberry Pi doesn't have the memory to build Flutter, so build it on another machine with `npm run pack:flutter-web`, which packs it as `release/mytv-flutter-web-<version>.tar.gz`, then unpack that into `clients/flutter/build` on the Pi (it contains a `web` folder) and restart the server. To keep the build somewhere else, set `MYTV_FLUTTER_WEB_DIR` in `.env` to the folder that holds `index.html`, and unpack into it without the tarball's top `web` folder: `tar -xzf mytv-flutter-web-<version>.tar.gz -C <that folder> --strip-components=1`.
- **HTTPS:** The port only answers on the server machine itself, which is handy for trying it in a browser there. An installed app only opens without a connection when it came from an HTTPS address, so phones reach it through Caddy on the same machine. The server prints the Caddyfile from its `.env`:

  ```bash
  npm run -s caddyfile > Caddyfile
  ```

  The phone app is then at `https://mytv.local:3001` or `https://mytv.home.arpa:3001`. The `.local` name is the server's mDNS name (`MDNS_NAME`), and the `.home.arpa` one needs a local DNS record; set `HTTPS_NAME` if the record has a different name. `FLUTTER_WEB_HTTPS_PORT` changes the port. The web app stays on plain HTTP at port 3000. After changing any of them, print the Caddyfile again and reload Caddy.

  The desktop app and the [Linux server package](./SETUP.md#linux-server-deb) run their own Caddy with this config, so there's nothing to set up, and a restart picks up changed settings. To use a Caddy you already run instead, add the printed config to it and turn off **Start Caddy Server** in the desktop app's Settings, or set `RUN_BUNDLED_CADDY=false` in `.env`.

  Each phone installs from the phone app's address. Keep that address the same, because the app's data belongs to the address it was installed from.

### Database Migrations

MyTV includes a built-in migration system. After the app is updated, the server automatically updates the `mytv.db` schema if needed (using `PRAGMA user_version`).

### Running Multiple Instances

When running multiple instances of MyTV on the local network (e.g., dev/test/production) the following precautions are necessary to prevent cross-talk and confusion:

1. **Use Unique mDNS Names:** It is best to treat each database as having its own mDNS name by setting unique `MDNS_NAME` values in each instance's `.env` file (e.g., `mytv.local`, `mytv-dev.local`, `mytv-test.local`).  This avoids DNS caching issues and prevents the browser from mixing up local storage data across the instances since local storage data is segmented by hostname.
2. **Use Different Database Names:** The databases themselves can be given different names which also avoids browser local storage confusion. If providing different mDNS host names isn't an option, or just to create different db names to avoid confusion, configure the instances to use different file names such as `mytv-dev.db` vs `mytv.db` in the `.env`.

## Flutter Development

The native client lives in `clients/flutter/`. It is a separate Flutter
application with its own local SQLite database and test suite. The server can
run independently while the Flutter client is developed.

### Prerequisites

- A Flutter SDK compatible with `clients/flutter/pubspec.yaml`.
- Platform tooling for the target being run. Linux development works well from
  WSL when Flutter is installed inside WSL; Android, iOS, and Windows builds
  need their usual host-platform SDKs.
- A TMDB key if testing search, metadata refresh, or provider lookups. The key
  can be entered in Flutter Local Configuration or supplied by a trusted server
  that enables `PROVIDE_TMDB_KEY_TO_CLIENTS=true`.

### Run the client

From the repository root, either of these works:

```bash
# Through the npm wrapper, which stamps the build
npm run run:flutter -- -d linux

# Or directly with flutter
cd clients/flutter
flutter pub get
flutter run -d linux
```

The two run the same app. The wrapper (`scripts/flutter-stamped.js`) also passes
the `git describe` build stamp as `--dart-define=MYTV_BUILD`, so the About
screen shows which commit is running. A direct `flutter run`, including VS
Code's Run/F5, has no stamp, and About shows `Build: unstamped (dev)` instead.
The stamp is read once at launch, so hot reload and hot restart keep the old
one after a commit until the app is relaunched.

Use the normal Flutter device selector for another supported target. The
Flutter `.env` file is optional and is only a development fallback. Deployed
clients use stored Local Configuration instead.

For a server test, start the server in a separate terminal with
`npm run dev`, then use the Flutter welcome flow to discover or enter the
server and select a profile.

### Web build

```bash
npm run build:flutter-web
```

This fetches the browser SQLite engine into `clients/flutter/web/` (also
available alone as `npm run setup:flutter-web`, needed once before
`flutter run -d chrome`) and builds into `clients/flutter/build/web`. The
server serves that build on `FLUTTER_WEB_PORT` (bound to localhost) when it
finds it, so after a build, start the server and open the address it prints
for the Flutter web build in a browser on the same machine.
`flutter run -d chrome`, which uses a different port from the server, can show
the app but not connect to a server, because the server sends no cross-origin headers.
`scripts/start.sh` and `npm start` serve it too whenever the build is there, with no Flutter client
running.

To pack the build for a server that cannot build Flutter, such as a Raspberry Pi:

```bash
npm run pack:flutter-web                # build, then pack
npm run pack:flutter-web -- --skip-build  # pack the build already there, if it is current
```

This writes `release/mytv-flutter-web-<version>.tar.gz`, with MyTV's `LICENSE` and a `README.txt`
saying where to unpack it (`scripts/packFlutterWeb.js`).

A phone installs it from an HTTPS address only; see
[architecture](architecture.md#flutter-web-build) for how the build differs.

### Flutter conventions

- Show-management behavior comes from the web app. Before changing Watch Now,
  Library, Recs, show dialogs or show-state rules, read the matching web code
  (_Practical Entry Points_ in [PROJECT_OVERVIEW.md](./PROJECT_OVERVIEW.md#practical-entry-points)
  lists the files) and check [client-differences.md](./client-differences.md)
  for where Flutter deliberately differs. `ShowPayloadHelper` mirrors
  `src/lib/utils.ts`, and its tests come from web behavior cases, because tests
  written from the Flutter code only confirm what it already does.
- A rule both clients compute is held by a shared fixture
  ([Shared fixtures](#shared-fixtures)).
- A workflow used from both Home and Library (update progress, archive, add
  show) is one shared component, because page-specific copies drift.
- Local actions write to SQLite and queue a sync operation first. An ordinary
  user action does not wait on the server, since the app has to work without
  one.
- Take colors from `MyTvPalette.of(context)` roles rather than `MyTvColors`
  shades, so the widget also works in dark mode. A role's light value is the
  web's shade; where no role has the shade a widget needs, add one rather
  than shift the light color.
- Build from the shared pieces: `SurfaceCard`, `PageHeader`,
  `PageIconButton`, `MessageBox` and `TapTwiceDeleteButton` in
  `lib/src/theme/` and `lib/src/home/`; `UtilityPage`, `UtilitySection`,
  `WideButton` and `WebDialogCard` in `lib/src/theme/web_widgets.dart`;
  `myTvInputDecoration` for text fields.
- Use the web's Tailwind shadows as `BoxShadow`s (`palette.shadowSm`,
  `myTvShadow2xl`), not Material `elevation`, which renders much heavier.
- An explicit `style` on a `DropdownButtonFormField`, or a `textStyle` on a
  `TextButton` / `FilledButton`, replaces the theme's font rather than merging
  with it. Start from the theme's style (`labelLarge`, `titleMedium`) and
  `copyWith`.
- Messages show above pushed pages through `ToastLayer`; how pushed pages stay
  current is in [ui-patterns.md](./ui-patterns.md#pages-over-the-home-screen-flutter).

### Shared fixtures

A fixture in `test/fixtures/` at the repository root, read by both a server
test and a Flutter test, is how a rule is held the same in both clients: each
implementation is checked against the same expected result, without sharing
code. Add or update one with any rule ported from the web or changed in both,
before or alongside the code. The ones that cover whole workflows:

- `show-parity.json` (`server/tests/showParityFixtures.test.ts`,
  `clients/flutter/test/show_parity_fixtures_test.dart`): show
  classification: what a watched click advances to, caught up and new
  episodes, future-dated episodes and announced seasons, archived and
  suspended shows, specials and episode marks, and Library section membership
  and order. It should grow as edge cases are found.
- `backup-export.json`, `backup-merge.json` and `backup-recommendations.json`
  (`server/tests/backupImport.test.ts`,
  `clients/flutter/test/backup_import_test.dart`): the backup a device
  export must produce, and what Merge & Update, Replace (`expectedReplace`)
  and Import as Recommendations give.
- `share-import.json` (`server/tests/shareImport.test.ts`,
  `clients/flutter/test/share_import_service_test.dart`): how importing a
  share code treats each show. `share-bundle.json` does the same for the
  share-code message.
- `source-rules.json` and `service-suggestions.json`: a source's alias root,
  whether it can be watched now, its dependencies and the service a show
  resolves to, and which services are suggested for a show.

The others each hold one rule and are named where the rule is described in
[architecture.md](./architecture.md).

The backup fixtures carry an integrity hash, so after editing one, recompute
it with the server's own function, from the repository root:

```sh
DB_NAME=$(mktemp -d)/rehash.db node --import tsx --input-type=module -e '
  const fs = await import("node:fs");
  const { computeIntegrityHash } = await import("./server/routes/dataIO.ts");
  const f = JSON.parse(fs.readFileSync("test/fixtures/backup-merge.json", "utf8"));
  const { integrityHash, ...rest } = f.backup;
  console.log(computeIntegrityHash(rest));
  process.exit(0);'
```

In `backup-export.json` the hashed files are `expected.profile` and
`expected.showsOnly`, and its `hashVectors` hold awkward values (Unicode,
whole-number decimals) with their server hashes.

Syncing between the clients is tested against the real server API by
`npm run test:cross-client` (see [Verify changes](#verify-changes)).

### Verify changes

Run the narrowest relevant checks first. Before handing off a meaningful
Flutter change, use:

```bash
cd clients/flutter
dart format lib test cross_client
flutter analyze
flutter test
```

Focused tests are useful while working, for example:

```bash
flutter test test/show_payload_helper_test.dart
flutter test test/local_sync_service_test.dart
flutter test test/opportunistic_sync_service_test.dart
```

For a server or web change, format with Prettier (`.prettierignore` leaves
out the Flutter client and the Markdown docs):

```bash
npm run format
```

Server tests use Node's built-in test runner and temporary SQLite databases:

```bash
npm test
```

`npm test` runs `server/tests/*.test.ts`. Web app code runs there too:
`offlineQueue.test.ts` replays the offline queue against the real API, and
`webContexts.test.ts` renders `LibraryContext` and `RecsContext` in a
stand-in page (`happy-dom`, `@testing-library/react`), so a rule those two
keep is tested there, as is what a dialog built on them sends when it
saves. `npm run test:flutter` runs the Flutter suite from the
repository root.

`npm run test:cross-client` checks that changes made in one client reach the
other: it starts the server's API on a throwaway database and runs
`clients/flutter/cross_client/` against it, with Flutter's own sync code.
Run it after changing sync, or what the server stores or sends for a show,
recommendation, source or friend. It needs both Node and Flutter, so it stays out of the hooks;
CI runs it on every push. Arguments go on to `flutter test`, for example
`npm run test:cross-client -- --name "Flutter to web"`.

Markdown is checked with markdownlint (`.markdownlint-cli2.jsonc`):

```bash
npm run lint:md
npm run lint:md -- --fix   # fixes most findings
```

The same checks run in GitHub Actions (`.github/workflows/test.yml`) on every
push and pull request: Prettier formatting, Markdown, typecheck and server
tests, plus Flutter formatting, analysis, and tests, and the cross-client sync
test. The release workflow runs
them before packaging.

A pre-commit hook in `.githooks/` runs the fast checks earlier, so a failure
shows up before CI: Prettier, markdownlint, `dart format` and
`flutter analyze`, each only when its kind of file is staged, and the
personal-data check on every staged file. It takes a few seconds. Typecheck
and tests run only in CI, which also runs them before a release is packaged.
`npm install` turns the hook on (`scripts/install-hooks.js` sets
`core.hooksPath`), unless the clone already has its own hooks.
`git commit --no-verify` skips it.

The personal-data check (`scripts/check-personal-data.js`) keeps your own
names, email addresses, host names and home paths out of tracked files. You
keep the list of terms yourself, one per line, in
`notes/personal-data-terms.txt`. Git ignores `notes/`, since a committed list
would publish what it protects. The check fails until the file exists, so
create an empty one if you don't want a list:

```bash
mkdir -p notes
touch notes/personal-data-terms.txt
```

`notes/personal-data-allow.txt` is optional. It lists exact phrases where a
term is allowed, such as `SPDX-FileCopyrightText: 2026 Jeffrey Orlin`, and
`path:` lines for files to skip. Run the check with no arguments to read every
tracked file:

```bash
node scripts/check-personal-data.js
```

Static TypeScript checking is available through:

```bash
npm run lint
```

To look into something in the web app with a script, `scripts/browser-helper.js` builds it, starts a
throwaway server with sample titles and opens the page in headless Chromium through `playwright-core`.
Installing packages does not download a browser; on a machine without it, run
`npx playwright-core install chromium` once. When an agent should use it is in
[agent-profile.md](./agent-profile.md).

For behavioral work spanning the web and Flutter clients, also follow the
manual cases in [sync-scenarios.md](./sync-scenarios.md).

Flutter widget tests:

- In dialogs and sheets, `ensureVisible` before tapping: a tap on something
  scrolled out of view misses silently and can make a "nothing happened" test
  pass. Items of a lazily built list need `scrollUntilVisible` first.
- A headless widget-test render at phone size is a quick way to compare
  against `docs/screenshots/` before trying the app. Load Roboto and
  MaterialIcons from the Flutter SDK's `material_fonts`; monospace text
  renders as boxes there, which is only the test. An animated border can look
  stale in a render taken one frame after a rebuild.

### Local data and reset boundaries

The server and each Flutter installation have separate databases:

- The Node development server normally uses `mytv.db` at the repository root,
  unless `DB_NAME` changes it.
- A Linux/WSL Flutter development session normally stores its SQLite database
  under `clients/flutter/.dart_tool/sqflite_common_ffi/databases/` as
  `mytv_flutter_local.db`.
- Packaged desktop and mobile Flutter locations are platform-managed and should
  be inspected with platform tooling instead of assuming the development path.

Deleting the Flutter database resets that one client installation: profiles,
stored server configuration, local TMDB key fallback, queued operations, and
local entity copies are removed. It does **not** alter `mytv.db`. Stop Flutter
before doing this, and do not use it as a casual way to diagnose sync problems:
preserving the database is often necessary to inspect its queue and cursor.

Deleting or replacing `mytv.db` resets the server-side household state and is
a separate, much higher-impact operation. Shut down the server and back up the
file first. See the root README for normal export/import and backup behavior.

### Network discovery diagnostics

In household mode the server advertises `_mytv._tcp.local`. On Linux systems
with Avahi tools installed, this verifies what a Bonjour client can see:

```bash
avahi-browse -rt _mytv._tcp
```

The output should include the friendly server name, hostname, address, port,
and TXT fields such as `instanceId`, `serverName`, and `mdnsName`. A Node-only
alternative is:

```bash
node -e "const { Bonjour } = require('bonjour-service'); const bonjour = new Bonjour(); const browser = bonjour.find({ type: 'mytv' }, service => console.log(JSON.stringify(service, null, 2))); setTimeout(() => { browser.stop(); bonjour.destroy(); }, 8000);"
```

If these tools see a server but Flutter does not, the problem is likely the
Flutter discovery runtime, platform multicast permission, or network boundary,
not the server advertisement. If neither sees it, inspect the server startup
log, firewall, multicast support, and `.env` configuration.

## Occasional log noise

### `[mdns] Another MyTV server already announces "<name>"`

Two servers on the LAN share the same `MYTV_SERVER_NAME`. Before announcing,
each server spends about two seconds listening for other MyTV servers; if its
name is taken it announces as `<name> (2)` (then `(3)`, and so on) and logs
this warning. Both servers keep working: their `.local` hostnames are answered
separately ([server/mdns.ts](../server/mdns.ts)), and Flutter shows the
configured `serverName` from the announcement's TXT data, so the suffix isn't
visible. Two entries with the same label in Flutter's server list is the only
symptom. Set a distinct `MYTV_SERVER_NAME` on each server to tell them apart.

`MDNS_NAME` is different: it must be unique, because two hosts answering for
the same `.local` hostname is a real conflict that no software can resolve.

### `Error: Service name is already in use on the network`

This comes from `bonjour-service` itself. It appears only if two
servers with the same name start within the same couple of seconds, so neither
sees the other before announcing. The server that printed it isn't advertising
its service (its `.local` hostname still resolves). Restart it, and it will
see the other server and pick a free name.
