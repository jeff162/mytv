# MyTV User Setup Guide

> **Note:** These instructions are for the pre-compiled versions of the app. If you want to modify the code or build the app yourself, refer to the [Developer Documentation](./DEVELOPMENT.md).

The [README](../README.md#installing-mytv) explains which version to download. This guide has the steps for each one.

## Quick Links

- [Windows](#windows)
- [macOS](#macos)
- [Linux](#linux)
- [Linux Server (no desktop)](#linux-server-no-desktop)
- [Getting a TMDB API Key](#getting-a-tmdb-api-key)
- [Configuration (.env)](#configuration)
- [Where is My Data?](#where-is-my-data)
- [Uninstalling](#uninstalling)

## Windows

### Portable Version (Recommended for USBs/Secondary Drives)

The portable version (`MyTV-<version>-Portable.exe`) keeps everything in one directory.

1. Download `MyTV-<version>-Portable.exe` from the [Releases](https://github.com/jeff162/mytv/releases/latest) page.

2. Place the `.exe` in a dedicated folder (e.g., `D:\MyTV`).

3. Double-click the `.exe` to run. A `mytv-data` directory will be created next to it to hold the database and cache.

4. The first time, MyTV opens its **Settings**. Paste your [TMDB key](#getting-a-tmdb-api-key) and click **Save**.

### Installer Version (`MyTV-Setup-<version>.exe`)

The installer version acts like a standard application and stores its data in your user profile directory tree.

1. Download `MyTV-Setup-<version>.exe` from the [Releases](https://github.com/jeff162/mytv/releases/latest) page.

2. Run the installer and open MyTV.

3. The first time, MyTV opens its **Settings**. Paste your [TMDB key](#getting-a-tmdb-api-key) and click **Save**.

### Windows Firewall

The installer sets up Windows Firewall for MyTV and for Caddy, which gives phones the secure address they install the app from. Both are allowed on private networks and blocked on public ones, so Windows doesn't ask. Installing needs administrator rights for this.

The portable version can't set up the firewall, so the first time it starts, Windows asks twice whether to allow it on the network: once for MyTV and once for Caddy. Allow both on **Private networks**.

Either way, your home network needs to be a private one. In **Settings → Network & internet**, open your Wi-Fi or Ethernet connection and choose **Private network**.

## macOS

MyTV runs on Macs with Apple silicon.

1. Download the `.dmg` (or the `.zip`) from the [Releases](https://github.com/jeff162/mytv/releases/latest) page.

2. If using the `.dmg`, mount it and drag MyTV to your Applications folder.

3. Run MyTV. The first time, macOS says it could not verify MyTV. Click **Done**, then in **System Settings → Privacy & Security** click **Open Anyway** next to the message about MyTV.

4. The first time, MyTV opens its **Settings**. Paste your [TMDB key](#getting-a-tmdb-api-key) and click **Save**.

### macOS Network Access

The first time MyTV starts, macOS asks whether MyTV may find and connect to devices on your local network. Click **Allow**, so your phones can find MyTV by name. If the macOS firewall is on, it also asks whether Caddy, which gives phones the secure address they install the app from, may accept incoming network connections. Click **Allow** there too.

## Linux

The desktop app needs a desktop. To run MyTV on a system without one, or from an ssh connection, use the [Linux server package](#linux-server-no-desktop).

Download either the portable `.AppImage` or the installable `.deb` package from the [Releases](https://github.com/jeff162/mytv/releases/latest) page.

### Portable (AppImage)

1. Make the file executable: `chmod +x MyTV-<version>.AppImage`.

2. Run it: `./MyTV-<version>.AppImage`. If it stops with a sandbox error, run it with the `--no-sandbox` option: `./MyTV-<version>.AppImage --no-sandbox`.

3. If you see a "FUSE" error when running, install `libfuse2`: `sudo apt update && sudo apt install libfuse2`.

A `mytv-data` folder is created next to the AppImage to hold the database and cache. To upgrade, put the new AppImage in the same folder and it keeps using that data.

### Installable (.deb)

1. Install the package: `sudo apt install ./mytv_<version>_amd64.deb`.

2. Launch **MyTV** from your applications menu.

### First Start

The first time, MyTV opens its **Settings**. Paste your [TMDB key](#getting-a-tmdb-api-key) and click **Save**.

## Linux Server (no desktop)

For a Linux machine or Raspberry Pi without a desktop, use the `mytv-server` package. It includes everything it needs, including Caddy for the HTTPS address phones install the app from. A Raspberry Pi needs the 64-bit version of Raspberry Pi OS.

Download it from the [Releases](https://github.com/jeff162/mytv/releases/latest) page: `arm64` for a Raspberry Pi, `amd64` or `x64` for most other machines.

### A. Installable (.deb)

1. Install the package: `sudo apt install ./mytv-server_<version>_<arch>.deb`. MyTV starts right away, and at every boot.

2. Add your [TMDB key](#getting-a-tmdb-api-key) to `/etc/mytv/mytv.env`: `sudo nano /etc/mytv/mytv.env`.

3. Restart MyTV: `sudo systemctl restart mytv`.

The data is kept in `/var/lib/mytv`. Its log is shown by `journalctl -u mytv`.

### B. Tarball (other distributions)

1. Unpack it where the program should live: `tar -xzf mytv-server-<version>-linux-<arch>.tar.gz`.

2. Create the data folder and its settings, and add your [TMDB key](#getting-a-tmdb-api-key) to the `.env`: `mkdir -p ~/.local/share/mytv && cp mytv-server-<version>-linux-<arch>/.env.example ~/.local/share/mytv/.env`.

3. Start MyTV: `mytv-server-<version>-linux-<arch>/bin/mytv --server`. On its own, `mytv` lists what it can do.

4. To start it at boot, print its systemd unit with `mytv-server-<version>-linux-<arch>/bin/mytv --systemd-unit` and follow the instructions at the top.

To upgrade, replace the unpacked folder with the new one. The data stays in `~/.local/share/mytv`.

### Moving From a Git Checkout

1. Stop MyTV and remove it from PM2: `pm2 delete mytv && pm2 save`.

2. Copy `mytv.db` and `.env` from the checkout to where the package keeps them: for the `.deb`, stop the service (`sudo systemctl stop mytv`), copy `mytv.db` to `/var/lib/mytv` and `.env` to `/etc/mytv/mytv.env`, run `sudo chown mytv:mytv /var/lib/mytv/mytv.db`, then start it again (`sudo systemctl start mytv`). For the tarball, copy both into `~/.local/share/mytv`. The `cache` folder doesn't need to be copied.

3. If phones already use a Caddy you set up yourself, either keep it, by adding `RUN_BUNDLED_CADDY=false` to the settings, or stop it and let MyTV run its own. MyTV's own Caddy has a new certificate, so each phone then needs to trust it again.

## Getting a TMDB API Key

1. Sign up for an account at [The Movie Database (TMDB)](https://www.themoviedb.org/).

2. Go to **Account Settings \> API**.

3. Request an API Key (Developer).

4. Fill out the application form (use "MyTV Personal App" as title).

5. Copy the "**API Key (v3 auth)**". In the desktop app, paste it into **Settings** and click **Save**. For the server package, put it in the settings file as `TMDB_API_KEY=<your key>` and restart MyTV.

## Configuration

The desktop app's **Settings** covers the common settings (see [Configuring the Desktop App](../README.md#configuring-the-desktop-app)). Every setting is listed in [`.env.example`](https://github.com/jeff162/mytv/blob/main/.env.example), and any of them can be set by editing the `.env` file in the [data folder](#where-is-my-data). For the server package's `.deb`, the file is `/etc/mytv/mytv.env`. Restart MyTV after editing it.

**Windows:** Ensure the file is named exactly `.env`. If using Notepad, select **"All Files"** as the file type to prevent it from adding `.txt`.

## Important Usage Notes

### Single Instance Lock

To prevent database corruption, only **one instance** of MyTV can run against a given database at one time. Opening MyTV while it is already running will bring the existing window to the front rather than opening a second instance.

### Troubleshooting & Logs

If the app fails to start, click the **"Show Debug Log"** button in the server window. You can highlight and copy this text from the log window to provide it for support.

## Where is My Data?

All of MyTV's data (the SQLite database `mytv.db`, the local poster cache, and the `.env` settings) are kept in the Data Directory. The directory can be found via the **Open Data Directory** button in the MyTV server window.

By default, this is located at:

- **Windows (Installed):** `%APPDATA%\mytv`

- **Windows (Portable):** A `mytv-data` folder next to the portable `.exe`.

- **macOS:** `~/Library/Application Support/mytv`

- **Linux (`.deb`):** `~/.config/mytv`

- **Linux (AppImage):** A `mytv-data` folder next to the AppImage.

- **Linux server package:** `/var/lib/mytv` for the `.deb` (settings in `/etc/mytv/mytv.env`), or `~/.local/share/mytv` for the tarball.

**To Back up the data:** Just copy this folder! (Note: The `cache` directory does not need to be backed-up. While the app tries to keep this clean, it can safely be deleted anytime if it seems bloated.)

When MyTV runs its own Caddy, the folder also holds a `caddy` folder with the certificate your devices trust. Back it up along with `mytv.db`: if it is lost, every device has to install a new certificate.

### Uninstalling

1. Note where the [data folder](#where-is-my-data) lives

2. Use Windows Add/Remove programs if the windows installer was used. For a `.deb`, run `sudo apt remove mytv` (desktop app) or `sudo apt remove mytv-server` (server package). For the portable versions and macOS, just delete the application.

3. Delete the data folder if you are not planning on reinstalling
