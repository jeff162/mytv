# MyTV User Setup Guide

> **Note:** These instructions are for the pre-compiled versions of the app. If you want to modify the code or build the app yourself, refer to the [Developer Documentation](file:///C:/jamie/mytv-review/docs/DEVELOPMENT.md).

## Quick Links

- [Windows](#windows)

- [macOS](#macos)

- [Linux](#linux)

- [Configuration (.env)](#configuration)

- [Where is My Data?](#where-is-my-data)

- [Uninstalling](#uninstalling)

## Windows

### Portable Version (Recommended for USBs/Secondary Drives)

The portable version (`MyTV-...-Portable.exe` or `MyTV-...-win.zip`) keeps everything in one directory.

1. Download the portable version from the [Releases](https://github.com/jeff162/mytv/releases/latest) page.

2. Place the `.exe` in a dedicated folder (e.g., `D:\\\\\\\\MyTV`).

3. Create a `.env` file in the same folder as the `.exe` (see [Configuration](#configuration)).

4. Double-click the `.exe` to run. A `mytv-data` directory will be created next to it to hold the database and cache.

### Installer Version (`MyTV-...-Setup.exe`)

The installer version acts like a standard application and stores its data in your user profile directory tree.

1. Download the `-Setup.exe` from the [Releases](https://github.com/jeff162/mytv/releases/latest) page.

2. Run the installer and open MyTV.

3. In the MyTV server window, click the **Open Data Directory** button.

4. Create a `.env` file in the opened directory (`%APPDATA%\\\\\\\\MyTV`) (see [Configuration](#configuration)).

## macOS

1. Download the `.dmg` or `.zip` from the [Releases](https://github.com/jeff162/mytv/releases/latest) page.

2. If using the `.dmg`, mount it and drag MyTV to your Applications folder.

3. Run MyTV.

4. In the MyTV server window, click the **Open Data Directory** button.

5. Create a `.env` file in the opened directory (`~/Library/Application Support/MyTV`) (see [Configuration](#configuration)).

## Linux

## 1. Get an API key from TMDB

MyTV uses The Movie Database as its source of information. You can sign up and [get an API key](#getting-a-tmdb-api-key).

## 2. Download

Download either the portable `.AppImage` or the installable `.deb` package from the [Releases](https://github.com/jeff162/mytv/releases/latest) page.

### 3. Choose Your Installation Path

#### A. Portable (AppImage)

1. Make the file executable: `chmod +x MyTV-\\\*.AppImage`.

2. Create the data directory: `mkdir -p ~/.config/MyTV`.

3. Download the [`.env.example`](https://github.com/jeff162/mytv/blob/main/.env.example)) from GitHub and save it as `~/.config/MyTV/.env`.

4. **Note**: If you see a "FUSE" error when running, install `libfuse2`: `sudo apt update && sudo apt install libfuse2`.

## B. Installable (.deb)

1. Install the package: `sudo dpkg -i MyTV-\\\*.deb`.

2. Copy the included example config to your local directory: `mkdir -p ~/.config/MyTV && cp /usr/share/mytv/.env.example ~/.config/MyTV/.env`. *(Note: Path may vary based on your specific `.deb` structure)*.

### 4. Configuration

Edit `~/.config/MyTV/.env` and add your specific settings (see [Configuration](#configuration) for details).

### 5. Launch

- **AppImage**: Run the `.AppImage` file directly with the --no-sandbox qualifier. Omitting this results in a fatal sandbox error. There are issues related to running --no-sandbox but this is fine for a self-hosted, local network project, not so good for something more open to the outside world.

- **.deb**: Launch **MyTV** from your applications menu.

-This version of MyTV requires an x-display. To start this on a headless system or to run it from a ssh connection use the [built from source version](file:///C:/jamie/mytv-review/docs/DEVELOPMENT.md) and npm start or pm2 start ecosystem.config.cjs will start the server.

## Configuration

MyTV uses a `.env` file for configuration data. Without this file, show information will not be available.

1. If not starting with a .env.samples file create a file named `.env` in the MyTV data directory with the following. **Windows:** Ensure the file is named exactly `.env`. If using Notepad, select **"All Files (*.*)"** when saving to prevent Windows from naming it `.env.txt`.

```bash
# TMDB API Key (Best choice for Show Search and Release Dates)      
TMDB_API_KEY="[your key from https://www.themoviedb.org/]"      
      
# Optional: Try Gemini if TMDB is not available      
GEMINI_API_KEY="your_gemini_api_key"      
      
# Optional: Set a custom mDNS name (default is mytv.local)      
# MDNS_NAME="mytv"      
      
# Optional: Enable Bonjour service-browser discovery.
# Complains if multiple servers run on one network.      
# Leave false unless you specifically want `_http._tcp` browsing support.      
# ENABLE_BONJOUR=false
```

## Important Usage Notes

### Single Instance Lock

To prevent database corruption, only **one instance** of MyTV can run against a given database at one time. Opening MyTV while it is already running will bring the existing window to the front and give it focus.

### Troubleshooting & Logs

If the app fails to start, click the **"Show Debug Log"** button in the server window. You can highlight and copy this text from the log window to provide it for support.

### Getting a TMDB API Key

1. Sign up for an account at [The Movie Database (TMDB)](https://www.themoviedb.org/).

2. Go to **Account Settings \> API**.

3. Request an API Key (Developer).

4. Fill out the application form (use "MyTV Personal App" as title).

5. Copy the "**API Key (v3 auth)**" to the `.env` file.

6. Restart the MyTV application so it loads the new `.env` file.

## Where is My Data?

All of MyTV's data (the SQLite database `mytv.db`, the local poster cache, and the `.env` settings) are kept in the Data Directory. The directory can be found via the **Open Data Directory** button in the MyTV server window.

By default, this is located at:

- **Windows (Installed):** `%APPDATA%\\\\\\\\MyTV`

- **Windows (Portable):** A `mytv-data` folder next to the portable `.exe`.

- **macOS:** `~/Library/Application Support/MyTV`

- **Linux:** `~/.config/MyTV`

**To Back up the data:** Just copy this folder! (Note: The `cache` directory does not need to be backed-up. While the app tries to keep this clean, it can safely be deleted anytime if it seems bloated and any needed images will be redownload).

### Uninstalling

1. Note where the [data folder](#where-is-my-data) lives

2. Use Windows Add/Remove programs if the windows installer was used or for the portable windows version and for other platforms just delete the application.

3. Delete the data folder if you are not planning on reinstalling
