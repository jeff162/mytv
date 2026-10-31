# MyTV Development Guide

> **Note:** If you just want to run the app without setting up a build environment, download the latest release and follow the [User Setup Guide](./USER_GUIDE.md).

## Prerequisites

- Node.js (v20+)
- A TMDB key from [https://www.themoviedb.org/](https://www.themoviedb.org/) -or- a Google Cloud Project with the Gemini API enabled.
- A machine to run the server. A Firebase project is optional and only needed if you want to require Google authentication on every request.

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
   
   # Optional: Try to Gemini if TMDB is not available
   GEMINI_API_KEY="your_gemini_api_key"
   ```

   When adding a new server environment variable, add it to `.env.example`
   too, because that file is how a new setup discovers which settings exist.

4. **(Optional)** To require Firebase Google authentication on every request, set `AUTHORIZATION_REQUIRED=true` in `.env`, then copy `firebase-applet-config.json.example` to `firebase-applet-config.json` and replace the placeholder values with your project's config from the Firebase Console (Project Settings → Your apps → SDK setup and configuration). This is for hosting MyTV for independent users; household self-hosting can leave `AUTHORIZATION_REQUIRED` unset.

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

### ⚠️ Troubleshooting Native Modules

Because MyTV uses a native database driver (`better-sqlite3`), `npm run dev` may throw a `NODE_MODULE_VERSION` error after a production Electron build.

**To fix this, run:**

```bash
npm run rebuild:node
```

This re-compiles the database driver to match your system's Node.js version.

## Building the Desktop App (Electron)

MyTV uses Electron to package a standalone executable.

To build standalone packages for your operating system:

- **macOS**: `npm run pack:mac`
- **Windows**: `npm run pack:win`
- **Linux**: `npm run pack:linux`

Built executables will be located in the `release/` directory.

> **Note**: Because MyTV uses a native database driver (`better-sqlite3`), you should run the build command on the actual operating system you are targeting to ensure native bindings are correctly compiled.
> **Runtime Note**: Packaged Electron builds do not rely on ambient `NODE_ENV`. The launcher sets `APP_ROOT_PATH` and `MYTV_ELECTRON_RUNTIME` before importing `server.ts`, and the server uses those values to force static `dist/` serving instead of trying to start Vite middleware from inside the packaged app.

## Testing Production Build

To test the production web build locally without Electron:

1. `npm run build`
2. `npm start`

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

From the repository root:

```bash
cd clients/flutter
flutter pub get
flutter run -d linux
```

Use the normal Flutter device selector for another supported target. The
Flutter `.env` file is optional and is only a development fallback. Deployed
clients use stored Local Configuration instead.

For a household-server test, start the server in a separate terminal with
`npm run dev`, then use the Flutter welcome flow to discover or enter the
server and select a profile.

### Flutter conventions

- Show-management behavior comes from the web app. Before changing Watch Now,
  Library, show dialogs or show-state rules, read the matching web code (the
  parity checklist lists the files). `ShowPayloadHelper` mirrors
  `src/lib/utils.ts`, and its tests come from web behavior cases, because tests
  written from the Flutter code only confirm what it already does.
- `test/fixtures/show-parity.json` at the repository root is read by both the
  server and Flutter test suites. When show-classification behavior changes,
  add or update a fixture so both clients are held to the same result.
- A workflow used from both Home and Library (update progress, archive, add
  show) is one shared component, because page-specific copies drift.
- Local actions write to SQLite and queue a sync operation first. An ordinary
  user action does not wait on the server, since the app has to work without
  one.

### Verify changes

Run the narrowest relevant checks first. Before handing off a meaningful
Flutter change, use:

```bash
cd clients/flutter
dart format lib test
flutter analyze
flutter test
```

Focused tests are useful while working, for example:

```bash
flutter test test/show_payload_helper_test.dart
flutter test test/local_sync_service_test.dart
flutter test test/opportunistic_sync_service_test.dart
```

Server tests use Node's built-in test runner and temporary SQLite databases:

```bash
npm test
```

`npm test` first rebuilds `better-sqlite3` for Node if it was last built for
Electron, then runs `server/tests/*.test.ts`. `npm run test:flutter` runs the
Flutter suite from the repository root.

The same checks run in GitHub Actions (`.github/workflows/test.yml`) on every
push and pull request: typecheck and server tests, plus Flutter formatting,
analysis, and tests. The release workflow runs them before packaging.

Static TypeScript checking is available through:

```bash
npm run lint
```

For behavioral work spanning the web and Flutter clients, also follow the
manual cases in [sync-scenarios.md](./sync-scenarios.md) and the parity matrix
in [flutter-home-library-parity.md](./flutter-home-library-parity.md).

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

### `Error: Service name is already in use on the network`

This comes from `bonjour-service` (not MyTV) when its name-collision probe sees another responder on the LAN advertising the same `MyTV Tracker (XXXX)` service name. The XXXX suffix is 16 random bits picked at startup ([server/mdns.ts](../server/mdns.ts)), so two instances need to roll the same value at the same time for this to fire — roughly 1 in 65,536.

When it does happen, the consequences are mild:

- **mDNS hostname (`mytv.local`) is unaffected** — that's a separate channel from the Bonjour service name. The server stays reachable at its normal URL.
- Only **Bonjour service-browser discovery** is degraded for the instance that lost the probe. Users almost always reach the server via the hostname or an IP rather than a Bonjour browser, so this rarely matters.

The error is logged via `console.log(new Error(...))` inside the library — it isn't an event we can listen for and rewrite cleanly, so the stack trace appears in the log. Restarting the instance that printed it will reroll the suffix and almost certainly resolve the collision.
