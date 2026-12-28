# Changelog

Notable changes in each MyTV release, newest first. Changes waiting for the next release go under Unreleased.

## Unreleased

- Panels such as Update Show and Notes & Review now keep their controls in view as you scroll, with the X at the upper left and Save at the upper right.
- Closing a panel with unsaved changes asks before discarding them, and tapping outside it no longer loses them.
- Renamed the downloads so that each name gives the platform and then the processor type, such as `MyTV-<version>-Windows-x64-Setup.exe` and `mytv-<version>-server-linux-arm64.deb`. Files for the same platform are now listed together.

## 0.6.1 - 2026-12-25

- Fixed MyTV sometimes refusing to start because another program was using a port it needed, or because it mistook itself for another running copy.
- The macOS and Linux AppImage downloads now have the platform in their names: `MyTV-<version>-Mac-arm64.dmg` and `MyTV-<version>-Linux-x64.AppImage`.

## 0.6.0 - 2026-12-24

The first release of MyTV, a personal show tracker: follow the shows you are watching, get notified when new episodes and seasons arrive, and share recommendations with friends.

- **Desktop app** for Windows (installed or portable), macOS and Linux (AppImage or `.deb`). Acts as the server, which can either simply provision devices (phones, tablets, etc) or also act as a server to coordinate between the devices and support browser access on the local network.
- **Linux server packages** (`.deb` or tarball, for x64 and arm64) for running a 'headless' (no display) server.

See the [Setting Up MyTV](https://github.com/jeff162/mytv/blob/main/docs/SETUP.md) to get started.
