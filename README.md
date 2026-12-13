# MyTV

[![Download Latest Release](https://img.shields.io/github/v/release/jeff162/mytv?label=Download&style=for-the-badge)](https://github.com/jeff162/mytv/releases/latest)

MyTV is a personal show tracker designed to help manage what you are watching across streaming services. It monitors episode availability and signals when new content or seasons are released. MyTV is designed to run on a phone or tablet either as a standalone application or in conjunction with a household server it can use for synchronization, backups, household sharing and software updates.

A household server can be any machine running Windows, macOS or Linux. On macOS MyTV is installed into the Applications folder the same as other applications on an Apple computer. On Windows and Linux MyTV is available either as a portable version, which can be run from any directory and keeps everything in that directory, or as an application installed in the system directories, which keeps its data in the user's directory. Phones and tablets obtain a copy of the application from a server. After installing on a phone or tablet, the server can be shut down and only started when needed or left running. The server version publishes an address which can be used to run the app in a browser.

Each user creates their own profile which tracks what shows they are watching. If a user wants their profile on multiple devices it is easiest to leave the server running and the server will synchronize the profiles when the devices connect. The server also supports sending recommendations to other people who are connected and it acts as a backup should the device decide to evict the application due to space constraints (this is unlikely once the app is installed on the home screen but possible).

For a project-level description of the product direction, current Flutter work, and remaining work, see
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

MyTV is designed for **household-LAN deployment** and assumes physical-presence trust by default, and the data it handles is not considered sensitive. Before deploying, know what that means for your data:

- **No authentication** — Anyone on your local network can connect, download the app, and pick from the profiles on the server. This is **not** appropriate for an internet-facing deployment.
- **Backups are not encrypted.** Exported `mytv-backup-*` files are plain JSON with a SHA-256 integrity hash. The hash validates integrity; it is not authentication. Store backups somewhere you'd be comfortable storing your watch history.
- **Friend-share messages are plain text.** A share message lists its shows in plain text and ends in a MyTV sharing block which has a SHA-256 integrity hash to detect any damage. Anyone who sees the message can read what was recommended, and anyone who knows a profile ID could send recommendations in that profile's name.
- **Installing the server's certificate trusts it for every website.** For a device to install a PWA, the app must be served over a valid HTTPS connection. This means there must be a trusted certificate on the device. MyTV uses Caddy to serve HTTPS and Caddy generates a certificate which must be installed before the PWA app can be saved to/installed on the home screen. Adding this certificate as a trusted root certificate means that the device/browser will trust any site signed by this certificate, so the private key for this certificate should be treated with care. MyTV keeps Caddy's private key readable only by the MyTV installation and allows only MyTV to reconfigure Caddy. Use `mytv --check-certificate` on the server to validate the fingerprint of the certificate displayed on the device/browser. MyTV can also be configured to use an existing Caddy installation if one exists. In this case MyTV does not have control over access to Caddy's private key so it is up to the system maintainer to treat it with care.

## Quick Start

### Option 1: Pre-built Binary (Easiest)

1. Download the version for your OS from [Releases](https://github.com/jeff162/mytv/releases/latest).
2. Follow the [User Setup Guide](./docs/USER_GUIDE.md).

### Option 2: Build from Source

1. Clone the repo.
2. Run `npm install`, `npm run pack:flutter-web` and `npm run dev`.
3. See [Development Docs](./docs/DEVELOPMENT.md) for details.

## How Devices Use MyTV

One machine on the network runs the MyTV server: the [desktop app](./docs/USER_GUIDE.md) on Windows, macOS or Linux, or the [server package](./docs/USER_GUIDE.md#linux-server-no-desktop) on a Linux machine or Raspberry Pi. The other devices obtain the MyTV app from that server.

- **Phones and tablets** install the MyTV app from the server's HTTPS address, `https://mytv.local:3001` (by default). The downloaded app keeps its own copy of the shows, works without a connection, and syncs with the server when it is back on the home network.
- **Laptops and desktops** install it the same way from Chrome, Edge or Safari, or just open the HTTPS address in a browser.
- **Any browser** can open MyTV at `http://mytv.local:3000` with nothing to set up, as long as it can reach the server. This is the web app; it needs the server, and is not installed on the device. On the machine running the desktop app, it is the app's own address.
- Generally laptops and desktops use the `http://` address unless they have a need to run disconnected.

### Why HTTPS

The MyTV app is a web app that installs to the Home Screen, rather than a native app from an app store. Browsers only let a web app install and run disconnected when it comes from an HTTPS address. The server uses a program called [Caddy](https://caddyserver.com/) to provide the HTTPS connection. This is the only reason for HTTPS: it is not there to protect MyTV's data (see [Trust Model](#trust-model--deployment-assumptions)).

Caddy generates a certificate for the installation, and it needs to be loaded onto whatever will be using the HTTPS version of the app before installing the app.

### Installing the App on a Device

1. Open a browser via http on the system running the downloaded copy (or connect a browser to a server if it is running in server mode), for example `http://mytv.local:3000`.
2. Go to the settings tab and scroll down to the bottom and click on **Set Up Another Device**. This will display a QR code with the HTTPS address the devices need.
3. Scan the QR code on the device and follow the link. This will open a page to help you download the certificate and install it as trusted on the device. You will have to continue past the untrusted certificate warning to get to the first page.
4. Download the certificate to the device, add it to the certificate store, and mark it as trusted. Once that is done, close the browser and open the address again. The app should load without the certificate warning.
5. The final step is to "Install" the app:
   - **iPhone/iPad**: tap **Share**, then **Add to Home Screen**.
   - **Android**: in Chrome's menu, tap **Add to Home screen**, then **Install**.
   - **PC/Mac**: in Chrome or Edge, choose the install button at the right of the address bar. In Safari on a Mac, choose **File**, then **Add to Dock**.
6. Open the installed app and create a profile or choose an existing profile there.

To get started it may be easier to create the profile in a browser on a laptop, add the various shows you are watching with your current progress (if desired) and create the list of streaming services you are using. This can all be done from the phone/tablet as well.

If the server's certificate changes, the app on a device will stop working without any error or notice. It simply presents a blank screen and will refuse to load if a connection to the server can be made (it will work disconnected but not connected). If you connect to the `http://mytv.local:3000` page and go to settings you will probably see a note that the server's certificate has changed. If this is not expected you should investigate the cause. Otherwise you can dismiss the warning and use the QR code to repeat the certificate download and installation process on a device. The installed app on the device is fine: once the new certificate is loaded as trusted, it will start working again.

If after adding the app to your home screen on an iPhone the icon is the letter M rather than MyTV's icon, then the certificate is not installed as trusted. Remove the app from the home screen, follow the steps to get the certificate installed/trusted, and add it to the home screen again.

## Getting Started

Put the app on your phone with the steps in [Installing the App on a Device](#installing-the-app-on-a-device). Once it's there:

**Getting a TMDB key onto the phone.** The app searches for shows and checks for new episodes on its own, so it needs its own TMDB key. The easiest way is to let the server share its key: set `PROVIDE_TMDB_KEY_TO_CLIENTS=true` in the server's `.env` and restart it. The first time a phone connects, it copies the key and says *TMDB API key copied from server*. To fetch it later, or to replace an old key after you change the server's, use the download button beside the key in **Settings > Local Configuration**. Without a server key to share, paste your own into the same field and tap **Save Settings** ([getting a key](./docs/USER_GUIDE.md#getting-a-tmdb-api-key)).

**Do I need to keep the server running?** No. The server is needed to install the app, and after that the app works on its own: it keeps its own copy of your shows and runs without a connection. The server matters for three things: syncing between devices, backing up the phones' data, and delivering updates. A laptop that runs the desktop app now and then is fine. Each phone catches up whenever both are on the same network.

**What if my server is only on sometimes?** Changes made on different devices meet when each one syncs. A phone that never connects again is on its own, so its data is its only copy (see [Backups](#data-storage-locations--backups)).

**Can I use it away from home?** The app works anywhere. It syncs when it can reach the server, either at home or over a VPN like [Tailscale](https://tailscale.com/).

**How do I get updates?** Update the server and the phones follow. Download the new version from [Releases](https://github.com/jeff162/mytv/releases/latest) and install it over the old one. Your data stays where it is. For the Linux server package, `sudo apt install ./mytv-server_<version>_<arch>.deb` updates the `.deb`, and replacing the unpacked folder updates the tarball. Each phone picks up the new version at its next launch while it can reach the server. If it doesn't, a banner offers **Tap to reload**, and **Settings > About** shows that a new version is waiting.

**How do I find out about new versions?** MyTV doesn't check for you. On GitHub, choose **Watch > Custom > Releases** on the MyTV repository to get an email for each release.

**Moving the server to another machine:** keep the same MyTV name (`MDNS_NAME`) and ports, and the phones keep their data. Each device then needs to trust the new server's certificate. Move the server's data with **Export Data** and **Import Data**, or by copying its data folder.

## Using MyTV

### Household Sources

Sources are the streaming services and channels where you watch your shows. Each profile starts with its own list. If your household shares the same services, turn on **Household Sources** in **Settings > Options**. Every profile that turns it on shares one list, so a source added or changed by one person is there for everyone sharing it.

When you turn it on, your sources are added to the household list and your own list is kept in case you change your mind. When you turn it off, you choose whether to go back to your old list or keep a copy of the household's. Your shows keep their sources either way.

### Sharing Recommendations

People on the same server can share recommendations directly and friends on different servers can share recommendations via text. Friends are registered by sharing their user id after which messages from that friend can be added to the list of recommended shows. Air date details and community review information from TMDB is added to the listed recommendations. You can also share your entire library of shows with friends by using the "Export Data" button in Settings and selecting "Export as Recommendations". This generates a file containing all your shows that can be sent to friends in your network. Messages list the shows in plain text, so a friend without MyTV can read them too, and carry an integrity hash so a message damaged on the way is refused rather than imported wrong.

## The Flutter Client

The MyTV app is the Flutter client in [clients/flutter](./clients/flutter). It runs on its own SQLite database, discovers or connects to a household server, and syncs shows, sources, recommendations, and contacts with it.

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
- **Desktop App**: Runs the household server with a small control window, without building from source.
- **Self-Hosted Database**: SQLite (`mytv.db`);
- **The MyTV App**: Installs on iPhone, iPad, Android and computers from the server's HTTPS address, and works without a connection ([How Devices Use MyTV](#how-devices-use-mytv)).
- **mDNS Discovery**: The server is found on the home network as `mytv.local`, and the web app is at `http://mytv.local:3000`.
- **Multiple users**: Anyone with local network access can pick their own profile. For outside access to a household instance, Tailscale or a similar VPN should be used.

## Tech Stack

- **Frontend**: React 19, Tailwind CSS 4, Motion (Animations), Lucide Icons.
- **Backend**: Node.js (Express), SQLite (`better-sqlite3`).
- **AI**: (Optional) Google Gemini API for fallback show metadata lookup.

## Local Network Access

MyTV advertises itself as `mytv.local` on the local network (or at whatever mDNS name is set in the .env file).

- **URL**: [http://mytv.local:3000](http://mytv.local:3000)
- **Bonjour**: Optional. Set `ENABLE_BONJOUR=true` in `.env` only if you want `_http._tcp` service-browser discovery in addition to the normal `mytv.local` hostname lookup.
- **Troubleshooting**:
  - Ensure the server's firewall allows **mDNS (UDP Port 5353)**.
  - Ensure the server's firewall allows incoming connections on port **3000**.
  - If `mytv.local` fails, try using the server's IP address directly (shown in the server console or debug log on startup).
  - If the browser says the server doesn't answer to the name you used, add that name to `ALLOWED_HOSTS` in `.env` and restart the server. MyTV answers to its IP address, its `.local` and `.home.arpa` names, its HTTPS name and the computer's own name, and refuses the rest so a web page can't use a name of its own to reach your data.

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
- **The MyTV app on a phone or tablet**: The app keeps its data on the device, inside the browser that installed it, and nowhere else until it connects to a server. A household server is the easy backup: once the app syncs with it, a new or reset phone gets everything back by connecting, even if the server is only switched on now and then ([Getting Started](#getting-started)). Without one, use **Export Data** in the app's **Settings > Manage Data** to save a backup file, and **Import Data** to load it on another device. Deleting the app from an iPhone's Home Screen, or clearing Chrome's data for its address on Android, erases the app's copy.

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

[PM2](https://pm2.keymetrics.io/) is recommended for a local production instance run from a git checkout, to keep the app running and restart it on boot. On Linux and Raspberry Pi, the [server package](./docs/USER_GUIDE.md#linux-server-no-desktop) does this without Node or PM2.

1. Install PM2: `npm install -g pm2`
2. Start the app: `pm2 start ecosystem.config.cjs`
3. Ensure it starts at boot: `pm2 startup && pm2 save`

#### The Phone App (Flutter Web Build)

On iPhone and Android the installed app is the Flutter client's web build, served by the MyTV server on its own port (`FLUTTER_WEB_PORT`, 3003 by default). The server serves it whenever it finds a build, and the desktop app has one built in.

- **Getting the build:** Each release includes `mytv-flutter-web-<version>.tar.gz`. Unpack it into `clients/flutter/build` in the MyTV folder (it contains a `web` folder) and restart the server. A Raspberry Pi doesn't have the memory to build Flutter, so this is the way to get it there. With Flutter installed, `npm run build:flutter-web` builds the same thing in place, and `npm run pack:flutter-web` also packs it as `release/mytv-flutter-web-<version>.tar.gz` to copy to another server. To keep the build somewhere else, set `MYTV_FLUTTER_WEB_DIR` in `.env` to the folder that holds `index.html`, and unpack into it without the tarball's top `web` folder: `tar -xzf mytv-flutter-web-<version>.tar.gz -C <that folder> --strip-components=1`.
- **HTTPS:** The port only answers on the server machine itself, which is handy for trying it in a browser there. An installed app only opens without a connection when it came from an HTTPS address, so phones reach it through Caddy on the same machine. The server prints the Caddyfile from its `.env`:

  ```bash
  npm run -s caddyfile > Caddyfile
  ```

  The phone app is then at `https://mytv.local:3001` or `https://mytv.home.arpa:3001`. The `.local` name is the server's mDNS name (`MDNS_NAME`), and the `.home.arpa` one needs a local DNS record; set `HTTPS_NAME` if the record has a different name. `FLUTTER_WEB_HTTPS_PORT` changes the port. The web app stays on plain HTTP at port 3000. After changing any of them, print the Caddyfile again and reload Caddy.

  The desktop app and the [Linux server package](./docs/USER_GUIDE.md#linux-server-no-desktop) run their own Caddy with this config, so there's nothing to set up, and a restart picks up changed settings. To use a Caddy you already run instead, add the printed config to it and turn off **Run MyTV's own Caddy** in the desktop app's Settings, or set `RUN_BUNDLED_CADDY=false` in `.env`.

  Each phone installs from the phone app's address. Keep that address the same, because the app's data belongs to the address it was installed from.

#### Database Migrations

MyTV includes a built-in migration system. After the app is updated, the server automatically updates the `mytv.db` schema if needed (using `PRAGMA user_version`).

### Desktop App (Electron)

MyTV includes built-in support for packaging as a standalone Desktop application via **Electron**. This compiles the Express backend and React frontend into a single executable that runs its own server instance.

- The desktop app opens a small control window to keep the server running and provide network details.
- It always uses the port set by `PORT` (3000 by default) and reports an error if another program is already using it.
- It provides a link to open the app in your default browser.
- Network access requires allowing the app through your firewall during its first run.

#### Configuring the Desktop App

Click **Settings** in the desktop app's window to set the TMDB API key. The window opens to Settings when no key is set, since show search doesn't work without one.

- **TMDB tab**: the key, with a link to TMDB's page for getting a free one and a **Test** button that asks TMDB whether it accepts the key (a newly saved key is checked automatically). Also the watch region and whether devices can copy the key. These apply as soon as they're saved.
- **Advanced tab**: server name, network name, port, whether to run MyTV's own Caddy, and Gemini key. The defaults work, and changes apply after **Restart MyTV**.

Settings are saved in a `.env` file in the data folder, which can also be edited by hand for any setting in [.env.example](./.env.example):

- **Windows**: `%APPDATA%\MyTV\.env`
- **macOS**: `~/Library/Application Support/MyTV/.env`
- **Linux**: `~/.config/MyTV/.env`
- **Windows Portable**: `mytv-data\.env` alongside the executable. A `.env` next to the executable is read too, but the one in `mytv-data` wins.

A setting set in the system environment wins over the file, and Settings shows it without letting it be changed. The database and poster cache are always kept in the data folder, so `DB_NAME` isn't needed.

#### Building the Desktop App

Build the Flutter web build first (`npm run build:flutter-web`), because the package carries the build in `clients/flutter/build/web`. Packaging stops if that build is missing or older than the Flutter code, and says what to run. Packaging also downloads Caddy for the package's platform. To build standalone executable packages for your operating system:

- **macOS**: `npm run pack:mac` (Creates both a `.dmg` installer and a `.zip` archive)
- **Windows**: `npm run pack:win` (Creates both a `.exe` installer and a portable `.exe`)
- **Linux**: `npm run pack:linux` (Creates a portable `.AppImage` and a `.deb` package)
  - *For Raspberry Pi (ARM):* Run this command directly on your Raspberry Pi. It will automatically detect the ARM architecture and build the native SQLite bindings correctly.

> **Note:** Because MyTV uses a native database driver (`better-sqlite3`), you should run the build command on the actual operating system you are targeting (e.g., run `pack:mac` on a Mac, `pack:win` on Windows) rather than trying to cross-compile apps for other systems. For Windows, that means a checkout on Windows itself (`npm install`, then `npm run pack:win`), not WSL.

Built executables are located in the `release/` directory.

## Folder Structure

- `/server.ts` - The Express server logic.
- `/database-migrations.ts` - Database schema evolution logic.
- `/ecosystem.config.cjs` - PM2 configuration.
- `/scripts/` - Start and Stop scripts for various platforms.
- `/src/App.tsx` - Main React entry point and routing.
- `/src/components/` - UI components (WatchNow, ShowList, RecList, etc.).
- `/src/lib/api.ts` - Client-side wrapper for interacting with the backend API.
- `/cache/` - Local directory for caching posters (created on first run).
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

- **Permissions**: Ensure the process has write permissions for `mytv.db` and the `cache/` folder.

## Configuration

By default MyTV runs without authentication — anyone who can reach the server can pick a profile and use the app. That's the right setup for household self-hosting. For remote access to your household instance, use a VPN like [Tailscale](https://tailscale.com/).

MyTV reads server configuration from a `.env` file. Start by copying [.env.example](./.env.example) to `.env`, then fill in the values that apply to your install. The desktop app keeps its `.env` in its data folder instead (see [Configuring the Desktop App](#configuring-the-desktop-app)).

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

# Optional: let native/device clients copy the server TMDB key into local settings.
# Unset/empty defaults to false.
#PROVIDE_TMDB_KEY_TO_CLIENTS=true
```

`PROVIDE_TMDB_KEY_TO_CLIENTS=true` is intended for trusted household deployments. When enabled, a Flutter/native client that connects to this server and has no local TMDB key can copy the server's `TMDB_API_KEY` into its own local settings, so it can keep using TMDB even when the server is unavailable. Clients should not automatically overwrite an existing local TMDB key.
