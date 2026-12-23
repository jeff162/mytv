# Changelog

Notable changes in each MyTV release, newest first. Changes waiting for the next release go under Unreleased.

## Unreleased

- **Start at login** for the desktop app on Windows and macOS, in Settings and the tray icon's menu. MyTV then starts in the tray without opening its window.
- The portable Windows version is now a zip, `MyTV-<version>-Windows-Portable.zip`, instead of a `.exe`. Make a folder for MyTV, extract the zip into it, and run `mytv-bin\MyTV.exe`. MyTV keeps its data in a `mytv-data` folder next to `mytv-bin`, so upgrading is deleting `mytv-bin` and extracting the new zip. To keep your data from the old portable version, move its `mytv-data` folder into the MyTV folder, next to `mytv-bin`.

## 0.6.0

The first release of MyTV, a personal show tracker: follow the shows you are watching, get notified when new episodes and seasons arrive, and share recommendations with friends.

- **Desktop app** for Windows (installed or portable), macOS and Linux (AppImage or `.deb`). It runs the server, which can either simply provision or act as a server to phones, tablets and browsers on the local network.
- **Linux server packages** (`.deb` or tarball, for x64 and arm64) for running a 'headless' (no display) server.

See the [Setting Up MyTV](https://github.com/jeff162/mytv/blob/main/docs/SETUP.md) to get started.
