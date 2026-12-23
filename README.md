# MyTV

[![Download Latest Release](https://img.shields.io/github/v/release/jeff162/mytv?label=Download&style=for-the-badge)](https://github.com/jeff162/mytv/releases/latest)

MyTV is a personal show tracker designed to help manage what you are watching across streaming services. It monitors episode availability and signals when new content or seasons are released. MyTV is designed to run on a phone or tablet either as a standalone application or in conjunction with a local server it can use for synchronization, backups, sharing and updates.

A server can be any machine running Windows, macOS or Linux. Phones and tablets obtain a copy of the application from a server. After installing on a phone or tablet, the server can be shut down and only started periodically, for backups or updates, the server can be configured to start at boot and always be available on the local network, or it can simply be started by hand periodically whenever it is wanted. The server version also supports a browser interface so profiles and the configuration can be managed from any computer on the local network.

Each user creates a profile which tracks what shows they are watching. If a user wants their profile on multiple devices it is easiest to leave the server running and the server handles the synchronization across the devices. The server also supports sending recommendations between profiles and it acts as a backup should the device decide to evict the application due to space constraints (this is unlikely once the app is installed on the home screen but possible).

<div align="center">
  <table>
    <tr>
      <td><img src="docs/screenshots/watch-now.png" width="240" alt="Watch Now — your next-to-watch episodes in one view"/></td>
      <td><img src="docs/screenshots/library.png" width="240" alt="Library — every show you've added, grouped by status"/></td>
      <td><img src="docs/screenshots/recs.png" width="240" alt="Recommendations — incoming and outgoing show recs from friends"/></td>
    </tr>
  </table>
</div>

## Contents

- **Using MyTV**
  - [Installing MyTV](#installing-mytv)
  - [Installation Instructions](#installation-instructions) and [Getting Started](#getting-started)
  - [Using MyTV](#using-mytv): household sources and sharing recommendations
  - [Features](#features)
  - [How Devices Use MyTV](#how-devices-use-mytv) and the [Trust Model](#trust-model--deployment-assumptions)
  - [Setting Up MyTV](docs/SETUP.md): step-by-step setup instructions and server settings
- **Working on MyTV**
  - [Project Overview](docs/PROJECT_OVERVIEW.md): start here before working on the code
  - [Building From Source](#building-from-source) and the [Development Guide](docs/DEVELOPMENT.md)
  - [Contributing](CONTRIBUTING.md), [Security Policy](SECURITY.md) and [Changelog](CHANGELOG.md)
- **About**
  - [License](#license) and [Acknowledgements](#acknowledgements)

## Installing MyTV

MyTV has two parts: the server, which runs on a computer, and the MyTV app, which a phone or tablet downloads from the server.

### Get a TMDB Key

MyTV gets its show information from The Movie Database (TMDB), which needs a key. The key is free:

1. Sign up for an account at [The Movie Database (TMDB)](https://www.themoviedb.org/).

2. Go to **Account Settings \> API**.

3. Request an API Key (Developer).

4. Fill out the form.

5. Copy the "**API Key (v3 auth)**" for use in the setup process.

### Pick a Version

MyTV comes in two flavors:

- **Desktop version**: a program with a window, for Windows, macOS or Linux.
- **Server version** for a Linux machine (x64 or arm64). MyTV runs in the background and can be started automatically.

On Windows and Linux, each version is available as an installable package or as a portable application. On macOS the only choice is the installable package. The versions provide the same functionality, the difference is whether there is a window associated with the application when it is running

- **Installable package**: installed like any other program, and removed the same way. Data is kept in the user's directory (for the server, in `/var/lib/mytv`).
- **Portable application**: nothing to install, the program goes in a folder of your choosing. The desktop versions keep their data in a `mytv-data` folder, next to the program (the AppImage) or next to its `mytv-bin` folder (Windows). The server tarball keeps it in `~/.local/share/mytv`.

## Installation Instructions

The following are the instructions for installing the various configurations:

| Machine | Installed | Portable |
| --- | --- | --- |
| Windows | [`MyTV-Setup-<version>.exe`](./docs/SETUP.md#windows-installer) | [`MyTV-<version>-Windows-Portable.zip`](./docs/SETUP.md#windows-portable) |
| Mac (Apple silicon) | [`MyTV-<version>-arm64.dmg`](./docs/SETUP.md#macos) | |
| Linux desktop | [`mytv_<version>_amd64.deb`](./docs/SETUP.md#linux-desktop-deb) | [`MyTV-<version>.AppImage`](./docs/SETUP.md#linux-desktop-appimage) |
| Linux server | [`mytv-server_<version>_amd64.deb`](./docs/SETUP.md#linux-server-deb) | [`mytv-server-<version>-linux-x64.tar.gz`](./docs/SETUP.md#linux-server-tarball) |
| Raspberry Pi (64-bit OS) | [`mytv-server_<version>_arm64.deb`](./docs/SETUP.md#linux-server-deb) | [`mytv-server-<version>-linux-arm64.tar.gz`](./docs/SETUP.md#linux-server-tarball) |

The Windows and macOS desktop versions can start MyTV automatically when you log in. The Linux desktop versions run only when you start them. The Linux server versions start when the machine boots (the tarball once it is set up as a service).

## Getting Started

Once the app is on your phone ([Set Up Phones and Tablets](./docs/SETUP.md#set-up-phones-and-tablets)):

**Do I need to keep the server running?** No. The server is needed to install the app, and after that the app works on its own: it keeps its own copy of your shows and runs without a connection. The server matters for three things: syncing between devices, backing up the phones' data, and delivering updates. A laptop that runs the desktop app now and then is fine. Each phone catches up whenever both are on the same network.

**What if my server is only on sometimes?** Changes made on different devices meet when each one syncs. A phone that never connects again is on its own, so its data is its only copy (see [Backups](./docs/SETUP.md#backups)).

**Can I use it away from home?** The app works anywhere. It syncs with the server at home, and away from home over [Tailscale](https://tailscale.com/) once the server has a name that works there (see [Using MyTV Away From Home](./docs/SETUP.md#using-mytv-away-from-home)).

**How do I get updates?** Update the server and the phones follow. Download the new version from [Releases](https://github.com/jeff162/mytv/releases/latest) and follow **Upgrading** in its [setup section](./docs/SETUP.md). Your data stays where it is. Each phone picks up the new version at its next launch while it can reach the server. If it doesn't, a banner offers **Tap to reload**, and **Settings > About** shows that a new version is waiting.

**How do I find out about new versions?** MyTV doesn't check for you. On GitHub, choose **Watch > Custom > Releases** on the MyTV repository to get an email for each release.

**Moving the server to another machine:** see [Moving the Server](./docs/SETUP.md#moving-the-server).

## Using MyTV

### Household Sources

Sources are the streaming services and channels where you watch your shows. Each profile starts with its own list. If your household shares the same services, turn on **Household Sources** in **Settings > Options**. Every profile that turns it on shares one list, so a source added or changed by one person is there for everyone sharing it.

When you turn it on, your sources are added to the household list and your own list is kept in case you change your mind. When you turn it off, you choose whether to go back to your old list or keep a copy of the household's. Your shows keep their sources either way.

### Sharing Recommendations

People on the same server can share recommendations directly and friends on different servers can share recommendations via text. Friends are registered by sharing their user id after which messages from that friend can be added to the list of recommended shows. Air date details and community review information from TMDB is added to the listed recommendations. You can also share your entire library of shows with friends by using the "Export Data" button in Settings and selecting "Export as Recommendations". This generates a file containing all your shows that can be sent to friends in your network. Messages list the shows in plain text, so a friend without MyTV can read them too, and carry an integrity hash so a message damaged on the way is refused rather than imported wrong.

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

## How Devices Use MyTV

One machine on the network runs the MyTV server: the desktop app on Windows, macOS or Linux, or the server package on a Linux machine or Raspberry Pi. The other devices obtain the MyTV app from that server.

- **Phones and tablets** install the MyTV app from the server's HTTPS address, `https://mytv.local:3001` (by default). The downloaded app keeps its own copy of the shows, works without a connection, and syncs with the server when it is back on the home network.
- **Laptops and desktops** install it the same way from Chrome, Edge or Safari, or just open the HTTPS address in a browser.
- **Any browser** can open MyTV at `http://mytv.local:3000` with nothing to set up, as long as it can reach the server. This is the web app; it needs the server, and is not installed on the device. On the machine running the desktop app, it is the app's own address.
- Generally laptops and desktops use the `http://` address unless they have a need to run disconnected.

### Why HTTPS

The MyTV app is a web app that installs to the Home Screen, rather than a native app from an app store. Browsers only let a web app install and run disconnected when it comes from an HTTPS address. The server uses a program called [Caddy](https://caddyserver.com/) to provide the HTTPS connection. This is the only reason for HTTPS: it is not there to protect MyTV's data (see [Trust Model](#trust-model--deployment-assumptions)).

Caddy generates a certificate for the installation, and it needs to be loaded onto whatever will be using the HTTPS version of the app before installing the app.

## Trust Model & Deployment Assumptions

MyTV is designed for **household-LAN deployment** and assumes physical-presence trust by default, and the data it handles is not considered sensitive. Before deploying, know what that means for your data:

- **No authentication** — Anyone on the local network can connect, download the app, and pick from the profiles on the server.
- **Backups are not encrypted.** Exported `mytv-backup-*` files are plain JSON with a SHA-256 integrity hash.
- **Friend-share messages are plain text.** A share message lists its shows in plain text and ends in a MyTV sharing block which has a SHA-256 integrity hash to detect any damage. Anyone who sees the message can read what was recommended, and anyone who knows a profile ID can send recommendations in that profile's name.
- **Installing the server's certificate trusts it for every website.** For a device to install a PWA, the app must be served over a valid HTTPS connection. This means there must be a trusted certificate on the device. MyTV uses Caddy to serve HTTPS and Caddy generates a certificate which must be installed before the PWA app can be saved to/installed on the home screen. *Adding this certificate as a trusted root certificate means that the device/browser will trust any site signed by this certificate, so the private key for this certificate should be treated with care.* MyTV keeps Caddy's private key readable only by the MyTV installation and allows only MyTV to reconfigure Caddy. Use `mytv --check-certificate` on the server to validate the fingerprint of the certificate displayed on the device/browser. MyTV can also be configured to use an existing Caddy installation if one exists. In this case MyTV does not have control over access to Caddy's private key so it is up to the system maintainer to treat it with care.

## Building From Source

1. Clone the repo.
2. Run `npm install`, `npm run build:flutter-web` and `npm run dev`.
3. See [Development Docs](./docs/DEVELOPMENT.md) for details, including running a household server from a checkout.

Before working on the code, read the [Project Overview](./docs/PROJECT_OVERVIEW.md). It describes the
architecture, the sync design, what is implemented, and the reasoning behind the design, and it points to
the rest of the documentation. [CONTRIBUTING.md](./CONTRIBUTING.md) covers how to submit changes.

## License

This project is source-available under the **PolyForm Noncommercial 1.0.0** license. See the [LICENSE](LICENSE) file for the full license text.

### Licensing & Store Distribution

**The DIY Route:** The source code may be cloned, inspected, modified, and built or installed onto personal devices using personal developer accounts, as long as the use is noncommercial.

**Possible Future Store Release:** An official pre-built version may be offered through the iOS App Store or Google Play Store in the future for people who would rather skip the build process and receive packaged updates.

**The Boundary:** This source code may not be used to redistribute, publish, sell, or offer this application through any public app store, commercial platform, paid service, or competing packaged distribution without separate written permission.

## Acknowledgements

This product uses the **[TMDB](https://www.themoviedb.org/) API** but is not endorsed or certified by TMDB. Show metadata, posters, watch-provider information, and air-date data are sourced from TMDB. You'll need your own TMDB API key (free, see [Get a TMDB Key](#get-a-tmdb-key)) to run MyTV.
