# MyTV

MyTV is a personal TV show tracker to manage a watchlist across multiple streaming services. It integrates with TMDB to find show details and schedules, offers an optional AI-powered fallback search (using Google Gemini) for complex queries, and can run on Firebase or be self-hosted using a local SQLite database.

## Features

- **Watch Now**: Tracks progress watching shows.
- **New Release Alerts**: Monitors shows for when new seasons or episodes become available.
- **One-Click Tracking**: Quickly mark episodes as watched.
- **Show Search**: Start typing the name of a show to see a list of potential matches.
- **Friend Recommendations**: Exchange recommendations via text.
- **Desktop App**: An optional standalone Electron build provides a self-contained server and control window, making it easy to run without Node installed.
- **Self-Hosted Database**: Uses SQLite when storing data locally (Firebase deployment is the other option)
- **Cross-Platform**: Works as a Web App on iOS and Android.
- **mDNS Discovery**: Local server is at `http://mytv.local:3000`.
- **Multiple users**: Anyone with local network access can have their own profile for a local version. The Firebase version can be shared if the google account is shared.

## Tech Stack

- **Frontend**: React 19, Tailwind CSS 4, Motion (Animations), Lucide Icons.
- **Backend**: Node.js (Express), SQLite (`better-sqlite3`).
- **AI**: (Optional) Google Gemini API for fallback show metadata lookup.
- **Auth**: Firebase Authentication (Google Login).

## Getting Started

### Prerequisites

- Node.js (v20+)
- A TMDB key from <https://www.themoviedb.org/> -or- a Google Cloud Project with the Gemini API enabled (for show data).
- A local machine to run the server -or- a Firebase project for Authentication.

### Installation

1. Clone the repository.
2. Install dependencies:

   ```bash
   npm install
   ```

3. Create a `.env` file based on `.env.example`:

   ```env
   # Best choice for Show Search and Release Dates
   TMDB_API_KEY="[from https://www.themoviedb.org/]"

   # Optional: Try to Gemini if TMDB is not available
   GEMINI_API_KEY="your_gemini_api_key"
   ```

4. **(Optional)** To use Firebase Authentication instead of Local Mode, copy `firebase-applet-config.json.example` to `firebase-applet-config.json` and replace the placeholder values with your project's config from the Firebase Console (Project Settings → Your apps → SDK setup and configuration). The real `firebase-applet-config.json` is gitignored. If the file is absent the app builds and runs in Local Mode; the Firebase config is loaded optionally at build time via `import.meta.glob`.

### Getting a TMDB API Key

1. Sign up for an account at [The Movie Database (TMDB)](https://www.themoviedb.org/).
2. Go to Account Settings > API.
3. Request an API Key (Developer).
4. Fill out the application form (use "MyTV Personal App" as title).
5. Copy the "API Key (v3 auth)" to the `.env` file.

### Running the App

#### Using Development Scripts

To start the app in development mode:

```bash
npm run dev
```

#### Using Production Scripts (Bundled)

Scripts for starting and stopping the application:

- **Linux / MacOS / Raspberry Pi**:
  - Start: `./scripts/start.sh`
  - Stop:  `./scripts/stop.sh`
- **Windows**:
  - Start: Double-click `scripts\start.bat` (uses PowerShell)
  - Stop:  Double-click `scripts\stop.bat` (uses PowerShell)

The app will be available at `http://localhost:3000` (or `http://mytv.local:3000`).

### Local Network Access

MyTV advertises itself as `mytv.local` on the local network (or at whatever mDNS name is set in the .env file).

- **URL**: [http://mytv.local:3000](http://mytv.local:3000)
- **Troubleshooting**:
  - Ensure the server's firewall allows **mDNS (UDP Port 5353)**.
  - Ensure the server's firewall allows incoming connections for **Node.js** on port **3000**.
  - If `mytv.local` fails, try using the server's IP address directly (shown in the server console on startup).

### Backups & Data Safety

For MyTV running on a local SQLite database storing the data in the `mytv.db` file:

- **To Backup**: Shut down the server and copy the `mytv.db` file to a safe location or cloud drive.
- **To Restore**: Shut down the server and put the new `mytv.db` file in the project root.
- **Export Data**: The "Export Data" button in Settings > Manage Data creates backups of your library. You can choose a **Complete Backup** (migrating to a new system or restoring all data including profiles and sources) or a **Shows-Only Backup** (useful if two systems which use different sources might want to just share show data).
- **Import Data**: Data exported from another MyTV instance can be imported here safely. Unlike copying/replacing `mytv.db`, importing a backup does a merge with the existing database so rename or delete `mytv.db` first if you want to start with a clean slate.
- **Images**: TMDB posters are cached in the `/cache` folder. This folder does not need to be backed up. Missing images are automatically downloaded.

For MyTV running in Firebase:

- **To Backup**: Use the "Export Data" function in Manage Data on the Settings page to create a Complete or Shows-Only backup.
- **To Restore**: Use the "Import Data" function in Manage Data on the Setting page. Imported backups are merged into the existing database.
- The Import/Export functions are also useful for moving between a Firebase hosted and a locally hosted database.

### Running Multiple Instances

When runing multiple instances of MyTV on the local network (e.g., dev/test/production) the following precautions are necessary to prevent cross-talk and confusion:

1. **Use Unique mDNS Names:** It is best to treat each database as having its own mDNS name by setting unique `MDNS_NAME` values in each instance's `.env` file (e.g., `mytv.local`, `mytv-dev.local`, `mytv-test.local`).  This avoids DNS caching issues and prevents the browser from mixing up local storage data across the instances since local storage data is segmented by hostname.
2. **Use Different Database Names:** The databases themselves can be given different names which also avoids browser local storage confusion. If providing different mDNS hostnames isn't an option, or just to create different db names to avoid confusion, configure the instances to use different file names such as `mytv-dev.db` vs `mytv.db` in the `.env`.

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

### Packaging & PWA Assets

MyTV is designed as a **Progressive Web App (PWA)**.

- **Instead of packaging for App Stores**: The app is **installed** directly from the browser.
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

This project is licensed under the MIT License - see the [LICENSE](LICENSE) file for details.

## Requirements & Platform Support

- **Node.js**: v18.0.0 or higher.
- **Platforms**: Windows, macOS, Linux, and Raspberry Pi (ARM).
- **Environment**: Configurable via `.env` file (see `PORT` variable).
- **Native Modules**: This project uses `better-sqlite3`. On Linux/Raspberry Pi, `build-essential` may need to be installed if pre-built binaries aren't available for the architecture.

### Deployment Tips

- **Reverse Proxy**: If hosting publicly, use Nginx or similar as a reverse proxy for SSL and security.
- **Permissions**: Ensure the process has write permissions for `mytv.db` and the `cache/` folder.
- **Firebase Authorized Domains**: For accessing the app via a network IP (e.g., `192.168.1.50`) or a custom domain, that address **must** be added to the "Authorized domains" list in the Firebase Console under **Authentication > Settings**. Firebase does not support wildcards or IP ranges.

## Configuration

The application supports a **Local Mode** for private self-hosting when a local server is available.

1. **Firebase (Auth)**: For `LOCAL_DB_MODE=false` in `.env` provide `firebase-applet-config.json` in the project root and the app will use Google Login for multi-user sync. This can be generated from the Firebase Console. This file is listed in .gitignore as it is best not to add it to the repo.
2. **Local Mode**:  When `LOCAL_DB_MODE=true` in `.env` the app runs in local mode and supports **Local Profiles** for other people on the local network.

## Sharing Recommendations

Friends can share recommendations via text. Friends are registered by sharing their user id and secret after which messages from that friend can be decoded and added to the list of recommended shows. Air date details and community review information from TMDB is added to the listed recommendations. You can also share your entire library of shows with friends by using the "Export Data" button in Settings and selecting "Export as Recommendations". This generates an encrypted file containing all your shows that can be sent to friends in your network.
