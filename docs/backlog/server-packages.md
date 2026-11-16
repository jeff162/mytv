# Server Packages for Linux and Raspberry Pi

An installable household server for Linux, including a Raspberry Pi, with no Electron. Today every
package is Electron, and the only way to run MyTV headless is a git checkout with `npm install`,
`npm run build` and PM2, which needs Node and a working native build of better-sqlite3 on the machine.

Not scheduled. The Flutter web tarball attached to each release already removes the step a Pi cannot do
(building Flutter); this removes the rest.

## Why not Electron

Electron opens a Chromium window, so it does not start on a headless machine (Raspberry Pi OS Lite)
without a desktop or a virtual display, and on a 1 GB Pi 3 the browser costs memory the server does not
need. What a household needs is the packaging: one download that installs and starts at boot. The
Electron AppImage and deb can stay for people who want a desktop app on Linux.

## What the package holds

- Node, the built server, and its production `node_modules` with the matching better-sqlite3 prebuild.
  better-sqlite3 ships `linux-x64` and `linux-arm64` prebuilds; there is none for 32-bit ARM, so a Pi
  needs 64-bit Raspberry Pi OS.
- The React build and the Flutter web build.
- A systemd unit, so the server starts at boot and restarts after a crash, replacing PM2.
- Its licenses, as the Electron packages carry them
  ([architecture.md](../architecture.md#desktop-app-electron)), plus Node's own `LICENSE`.

Built for x64 and arm64 in the release workflow (GitHub has arm64 Linux runners), as a `.deb` and a
plain tarball for other distributions.

## Open questions

- **Caddy.** Bundled, or a dependency from the distribution's packages. Caddy is part of a household's
  setup ([ADR-023](../decisions.md)), because phones install the web build only from an HTTPS address, so
  the package should leave it installed, configured (a Caddyfile for MyTV's two ports) and started by
  systemd rather than leave that to a guide. Bundling makes HTTPS work out of the box; Caddy is
  Apache-2.0, and Go compiles its dependencies into the binary, so their notices are owed too. The
  desktop app's plan for the same problem is in [laptop-provisioning.md](laptop-provisioning.md).
- **Where data and settings live.** A packaged install wants `/var/lib/mytv` and `/etc/mytv` (or the
  service user's home) rather than the checkout directory, and a migration note for households moving
  off a git checkout.
