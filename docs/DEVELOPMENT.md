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

## Occasional log noise

### `Error: Service name is already in use on the network`

This comes from `bonjour-service` (not MyTV) when its name-collision probe sees another responder on the LAN advertising the same `MyTV Tracker (XXXX)` service name. The XXXX suffix is 16 random bits picked at startup ([server/mdns.ts](../server/mdns.ts)), so two instances need to roll the same value at the same time for this to fire — roughly 1 in 65,536.

When it does happen, the consequences are mild:

- **mDNS hostname (`mytv.local`) is unaffected** — that's a separate channel from the Bonjour service name. The server stays reachable at its normal URL.
- Only **Bonjour service-browser discovery** is degraded for the instance that lost the probe. Users almost always reach the server via the hostname or an IP rather than a Bonjour browser, so this rarely matters.

The error is logged via `console.log(new Error(...))` inside the library — it isn't an event we can listen for and rewrite cleanly, so the stack trace appears in the log. Restarting the instance that printed it will reroll the suffix and almost certainly resolve the collision.
