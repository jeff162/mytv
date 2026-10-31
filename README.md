# MyTV

[![Download Latest Release](https://img.shields.io/github/v/release/jeff162/mytv?label=Download&style=for-the-badge)](https://github.com/jeff162/mytv/releases/latest)

MyTV is a personal show tracker designed to help manage your library across multiple streaming services. It monitors episode availability and signals when new content or seasons are released. Built with a "local-first" mindset, it allows you to make updates while offline or away from your home network, syncing changes once you reconnect to your household server.

Strategic client direction: Flutter native clients (iOS, Android, Windows, Linux) are the planned primary installed apps. The current React web app and Electron wrapper remain supported transition paths while the native client data layer is completed.

For a project-level description of the product direction, local-first design,
current Flutter work, and remaining work, see
[Project Overview](./docs/PROJECT_OVERVIEW.md).

<div align="center">
  <table>
    <tr>
      <td><img src="docs/screenshots/watch-now.png" width="240" alt="Watch Now — your next-to-watch episodes in one view"/></td>
      <td><img src="docs/screenshots/library.png" width="240" alt="Library — every show you've added, grouped by status"/></td>
      <td><img src="docs/screenshots/recs.png" width="240" alt="Recommendations — incoming and outgoing show recs from friends"/></td>
    </tr>
  </table>
</div>

## Trust Model & Deployment Assumptions

MyTV is designed for **household-LAN deployment** and assumes physical-presence trust by default. Before deploying, know what that means for your data:

- **No-auth mode (default)** — Anyone reachable on your local network can pick from the SQLite-backed profiles and use the app. This is the right setup for household self-hosting paired with Tailscale or a similar VPN for remote access; it is **not** appropriate for an internet-facing deployment.
- **Firebase-authenticated mode** — Set `AUTHORIZATION_REQUIRED=true` to require a valid Firebase Google login on every request. Use this when hosting MyTV for independent users who must not share each other's data.
- **Backups are not encrypted.** Exported `mytv-backup-*` files are plain JSON with a SHA-256 integrity hash. The hash detects tampering and accidental corruption; it is not authentication. Store backups somewhere you'd be comfortable storing your watch history.
- **Friend-share bundles are encrypted** end-to-end with the per-friend shared secret negotiated when you exchange profile IDs, so paste-and-send via any channel (email, Signal, etc.) remains private as long as the secret stays private.

## Quick Start

### Option 1: Pre-built Binary (Easiest)

1. Download the version for your OS from [Releases](https://github.com/jeff162/mytv/releases/latest).
2. Follow the [User Setup Guide](./docs/USER_GUIDE.md).

### Option 2: Build from Source

1. Clone the repo.
2. Run `npm install` and `npm run dev`.
3. See [Development Docs](./docs/DEVELOPMENT.md) for details.

## Flutter Client (WIP)

The Flutter native client lives in [clients/flutter](./clients/flutter).

- Current status: the local-first foundation and profile sync are working. The app runs standalone on its own SQLite database, discovers or connects to a household server, and syncs shows, sources, recommendations, and contacts with it. The Home, Library, Recommendations, and Settings tabs exist; matching the web app's polish is ongoing and tracked in the [parity checklist](./docs/flutter-home-library-parity.md).
- More detail: [Project Overview](./docs/PROJECT_OVERVIEW.md) (status and design) and [clients/flutter/README.md](./clients/flutter/README.md) (client layout)

Once Flutter SDK is installed locally:

1. `cd clients/flutter`
2. `flutter pub get`
3. `flutter run -d linux` (WSL/Linux)
4. `flutter run -d windows` (Windows host)
5. `flutter build linux --debug` or `flutter build linux --release` to produce a Linux bundle

The Flutter-specific README covers the client's code layout and local setup in more detail.

## Features

- **Watch Now**: Tracks progress watching shows.
- **New Release Alerts**: Monitors shows for when new seasons or episodes become available.
- **One-Click Tracking**: Quickly mark episodes as watched.
- **Show Search**: Start typing the name of a show to see a list of potential matches.
- **Friend Recommendations**: Exchange recommendations.
- **Desktop App (Current Path)**: An optional Electron standalone build provides a self-contained server and control window, making it easy to run without building from source (requires Node).
- **Self-Hosted Database**: SQLite (`mytv.db`);
- **Web Client (Current Path)**: Works as a browser app/PWA on iOS and Android.
- **mDNS Discovery**: Local server is at `http://mytv.local:3000`.
- **Multiple users**: Anyone with local network access can pick their own profile.  Firebase authentication is available to host a MyTV server for independent users who must not share data. Firebase authentication is not sufficient by itself to run an internet facing server. For outside access to a household instance, Tailscale or a similar VPN should be used.

## Tech Stack

- **Frontend**: React 19, Tailwind CSS 4, Motion (Animations), Lucide Icons.
- **Backend**: Node.js (Express), SQLite (`better-sqlite3`).
- **AI**: (Optional) Google Gemini API for fallback show metadata lookup.
- **Auth**: (Optional) Firebase Authentication (Google Login). Only needed when hosting for independent users.

## Local Network Access

MyTV advertises itself as `mytv.local` on the local network (or at whatever mDNS name is set in the .env file).

- **URL**: [http://mytv.local:3000](http://mytv.local:3000)
- **Bonjour**: Optional. Set `ENABLE_BONJOUR=true` in `.env` only if you want `_http._tcp` service-browser discovery in addition to the normal `mytv.local` hostname lookup.
- **Troubleshooting**:
  - Ensure the server's firewall allows **mDNS (UDP Port 5353)**.
  - Ensure the server's firewall allows incoming connections on port **3000**.
  - If `mytv.local` fails, try using the server's IP address directly (shown in the server console or debug log on startup).

### Data Storage Locations & Backups

Show data lives in the `mytv.db` SQLite file and posters are cached in `cache/`. The location of these files depends on your platform:

- **Node.js Server**: Created directly in the project root directory.
- **Desktop App (Installed)**: Securely stored in your system's user data directory:
  - **Windows**: `%APPDATA%\MyTV` (e.g., `C:\Users\<user>\AppData\Roaming\MyTV`)
  - **macOS**: `~/Library/Application Support/MyTV`
  - **Linux**: `~/.config/MyTV`
- **Desktop App (Windows Portable)**: A `mytv-data/` folder is created directly alongside the executable. This prevents conflicts with installed versions, allows you to cleanly run testing builds side-by-side with live versions, and makes application cleanup as simple as deleting the folder.

**Managing Backups:**

- **To Backup**: Shut down the server and copy the `mytv.db` file to a safe location or cloud drive.
- **To Restore**: Shut down the server and put the new `mytv.db` file into the appropriate data location above.
- **Export Data**: The "Export Data" button in Settings > Manage Data creates backups of your library. You can choose a **Complete Backup** (migrating to a new system or restoring all data including profiles and sources) or a **Shows-Only Backup** (useful if two systems which use different sources might want to just share show data).
- **Import Data**: Data exported from another MyTV instance can be imported here safely. Unlike copying/replacing `mytv.db`, importing a backup does a merge with the existing database so rename or delete `mytv.db` first if you want to start with a clean slate.
- **Images**: TMDB posters are cached in the `cache/` folder. This folder does not need to be backed up. Missing images are automatically downloaded.

### Running Multiple Instances

When running multiple instances of MyTV on the local network (e.g., dev/test/production) the following precautions are necessary to prevent cross-talk and confusion:

1. **Use Unique mDNS Names:** It is best to treat each database as having its own mDNS name by setting unique `MDNS_NAME` values in each instance's `.env` file (e.g., `mytv.local`, `mytv-dev.local`, `mytv-test.local`).  This avoids DNS caching issues and prevents the browser from mixing up local storage data across the instances since local storage data is segmented by hostname.
2. **Use Different Database Names:** The databases themselves can be given different names which also avoids browser local storage confusion. If providing different mDNS host names isn't an option, or just to create different db names to avoid confusion, configure the instances to use different file names such as `mytv-dev.db` vs `mytv.db` in the `.env`.

### Building & Deployment

#### Manual Deployment

1. **Build the static frontend**:

   ```bash
   npm run build
   ```

2. **Start the server**:

   ```bash
   npm start
   ```

#### PM2 (Recommended for 24/7 Hosting)

[PM2](https://pm2.keymetrics.io/) is recommended for the local production instance to ensure the app stays running and restarts on boot.

1. Install PM2: `npm install -g pm2`
2. Start the app: `pm2 start ecosystem.config.cjs`
3. Ensure it starts at boot: `pm2 startup && pm2 save`

#### Database Migrations

MyTV includes a built-in migration system. After the app is updated, the server automatically updates the `mytv.db` schema if needed (using `PRAGMA user_version`).

### Desktop App (Electron)

MyTV includes built-in support for packaging as a standalone Desktop application via **Electron**. This compiles the Express backend and React frontend into a single executable that runs its own server instance.

- The desktop app opens a small control window to keep the server running and provide network details.
- It automatically finds an available port to avoid conflicts.
- It provides a link to open the app in your default browser.
- Network access requires allowing the app through your firewall during its first run.

#### Building the Desktop App

To build standalone executable packages for your operating system:

- **macOS**: `npm run pack:mac` (Creates both a `.dmg` installer and a `.zip` archive)
- **Windows**: `npm run pack:win` (Creates both a `.exe` installer and a portable `.exe`)
- **Linux**: `npm run pack:linux` (Creates a portable `.AppImage` and a `.deb` package)
  - *For Raspberry Pi (ARM):* Run this command directly on your Raspberry Pi. It will automatically detect the ARM architecture and build the native SQLite bindings correctly.

> **Note:** Because MyTV uses a native database driver (`better-sqlite3`), you should run the build command on the actual operating system you are targeting (e.g., run `pack:mac` on a Mac, `pack:win` on Windows) rather than trying to cross-compile apps for other systems.

Built executables are located in the `release/` directory.

### Web App Installation & PWA Assets

MyTV is designed as a **Progressive Web App (PWA)**.

- **Web client installation**: The web app can be **installed** directly from the browser.
- **Target Platform Icons**: To customize the home screen icons, add `icon-192.png` and `icon-512.png` to a `public` folder and reference them in a `manifest.webmanifest`.
- **Packaging for Desktop**: While the Electron build provides a seamless desktop server experience, for users running the app via Node.js/PM2, the **PWA "Install"** feature is the better option to create a native-feeling client on your desktop without running an additional server.

#### How to Install

- **iPhone/iPad**: Open in Safari, tap the **Share** button, then **Add to Home Screen**.
- **Android**: Tap the menu (three dots) in Chrome, then **Install App**.
- **PC/Mac**: Click the "Install" icon in the address bar (Chrome/Edge).

## Folder Structure

- `/server.ts` - The Express server logic.
- `/database-migrations.ts` - Database schema evolution logic.
- `/ecosystem.config.cjs` - PM2 configuration.
- `/scripts/` - Start and Stop scripts for various platforms.
- `/src/App.tsx` - Main React entry point and routing.
- `/src/components/` - UI components (WatchNow, ShowList, RecList, etc.).
- `/src/lib/api.ts` - Client-side wrapper for interacting with the backend API.
- `/cache/` - Local directory for caching posters and avatars (created on first run).
- `mytv.db` - The SQLite database file (created on first run).

## License

This project is source-available under the **PolyForm Noncommercial 1.0.0** license. See the [LICENSE](LICENSE) file for the full license text.

### Licensing & Store Distribution

**The DIY Route:** The source code may be cloned, inspected, modified, and built or installed onto personal devices using personal developer accounts, as long as the use is noncommercial.

**Possible Future Store Release:** An official pre-built version may be offered through the iOS App Store or Google Play Store in the future for people who would rather skip the build process and receive packaged updates.

**The Boundary:** This source code may not be used to redistribute, publish, sell, or offer this application through any public app store, commercial platform, paid service, or competing packaged distribution without separate written permission.

## Acknowledgements

This product uses the **[TMDB](https://www.themoviedb.org/) API** but is not endorsed or certified by TMDB. Show metadata, posters, watch-provider information, and air-date data are sourced from TMDB. You'll need your own TMDB API key (free, see [Development Docs](./docs/DEVELOPMENT.md)) to run MyTV.

(Optional) Google Gemini is used as a fallback for show metadata when TMDB has no match.

## Requirements & Platform Support

- **Node.js**: v22.12.0 or higher.
- **Platforms**: Windows, macOS, Linux, and Raspberry Pi (ARM).
- **Environment**: Configurable via `.env` file (see `PORT` variable).
- **Native Modules**: This project uses `better-sqlite3`. On Linux/Raspberry Pi, `build-essential` may need to be installed if pre-built binaries aren't available for the architecture.

### Deployment Tips

- **Reverse Proxy**: If hosting publicly, use Nginx or similar as a reverse proxy for SSL and security.
- **Permissions**: Ensure the process has write permissions for `mytv.db` and the `cache/` folder.
- **Firebase Authorized Domains**: When Firebase authentication is enabled, accessing the app via a network IP (e.g., `192.168.1.50`) or a custom domain requires adding that address to the "Authorized domains" list in the Firebase Console under **Authentication > Settings**. Firebase does not support wildcards or IP ranges.

## Configuration

By default MyTV runs without authentication — anyone who can reach the server can pick a profile and use the app. That's the right setup for household self-hosting. For remote access to your household instance, a VPN like [Tailscale](https://tailscale.com/) is simpler than enabling auth.

MyTV reads server configuration from a `.env` file. Start by copying [.env.example](./.env.example) to `.env`, then fill in the values that apply to your install.

Common settings:

```env
# Required for show search, release dates, posters, and watch-provider data.
TMDB_API_KEY=your_tmdb_key_here

# Optional: region used for TMDB watch-provider suggestions.
TMDB_WATCH_REGION=US

# Optional: hostname advertised on the local network as http://mytv.local:3000.
MDNS_NAME=mytv

# Optional: friendly name shown to native/device clients during discovery.
MYTV_SERVER_NAME=MyTV

# Optional: require a shared password before new native/device clients join.
MYTV_DEVICE_JOIN_PASSWORD=

# Optional: let native/device clients copy the server TMDB key into local settings.
# Unset/empty defaults to false.
# PROVIDE_TMDB_KEY_TO_CLIENTS=true
```

`PROVIDE_TMDB_KEY_TO_CLIENTS=true` is intended for trusted household deployments. When enabled, a Flutter/native client that connects to this server and has no local TMDB key can copy the server's `TMDB_API_KEY` into its own local settings, so it can keep using TMDB even when the server is unavailable. Clients should not automatically overwrite an existing local TMDB key.

If instead you're hosting MyTV for independent users (each with their own data), enable Firebase authentication:

1. Set `AUTHORIZATION_REQUIRED=true` in `.env`.
2. Drop a `firebase-applet-config.json` (generated from the Firebase Console) at the project root. The file is gitignored — keep it out of the repo.

With `AUTHORIZATION_REQUIRED=true`, every API call must carry a valid Firebase Google login. Show data still lives in the same SQLite database (Firebase only supplies authentication and an optional `allowed_users` allowlist via Firestore).

## Sharing Recommendations

People on the same server can share recommendations directly and friends on different servers can share recommendations via text. Friends are registered by sharing their user id and secret after which messages from that friend can be decoded and added to the list of recommended shows. Air date details and community review information from TMDB is added to the listed recommendations. You can also share your entire library of shows with friends by using the "Export Data" button in Settings and selecting "Export as Recommendations". This generates a file containing all your shows that can be sent to friends in your network. The message contents are encrypted not so much for secrecy as to identify the author and to provide an integrity guarantee.
