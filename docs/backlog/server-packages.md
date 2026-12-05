# Server Packages for Linux and Raspberry Pi

An installable household server for Linux, including a Raspberry Pi, with no Electron. Today every
package is Electron, and the only way to run MyTV headless is a git checkout with `npm install`,
`npm run build` and PM2, which needs Node and a working native build of better-sqlite3 on the machine.

Scheduled as part of the HTTPS work, in the order in
[https-setup.md → Build order](https-setup.md#build-order). The Flutter web tarball attached to each
release already removes the step a Pi cannot do (building Flutter); this removes the rest.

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

## Command-line tools

Options on the server's entry point (`server.ts`, which the package's `mytv` command runs) that print
something and exit, without starting a server. A checkout reaches them through npm scripts. They are
printed rather than shipped as files to edit because every value in them is one the installation
already holds, and installing them needs root, which the server's user should not have. The idea and
much of the reasoning are from Luma (`backend/server_setup.py`, `docs/operations.md` → *LAN server*).
They go in `server/commandLine.ts` beside `--caddyfile`, which is built
([architecture.md](../architecture.md#local-app-hosting-household-instance)).

- **`--systemd-unit`:** the unit that starts the server at boot and restarts it after a crash, running
  as the user who printed it, from where the install actually is.
- **`--certificate-fingerprint`:** the fingerprint of Caddy's root certificate, read from Caddy's admin
  interface, so a device's download can be checked against a reading that did not pass through a
  browser ([https-setup.md](https-setup.md#installing-the-certificate)). Print SHA-256 and SHA-1, because the
  Windows certificate viewer shows only SHA-1 (as *Thumbprint*). It also says whether it matches the
  fingerprint the server remembers ([https-setup.md](https-setup.md#when-caddys-certificate-changes)).

## Open questions

- **Caddy.** Bundled, or a dependency from the distribution's packages. Caddy is part of a household's
  setup ([ADR-023](../decisions.md)), because phones install the web build only from an HTTPS address, so
  the package should leave it installed, configured (the `--caddyfile` output) and started by
  systemd rather than leave that to a guide. Bundling makes HTTPS work out of the box; Caddy is
  Apache-2.0, and Go compiles its dependencies into the binary, so their notices are owed too. The
  desktop app's plan for the same problem is in [laptop-provisioning.md](laptop-provisioning.md).
- **Where data and settings live.** A packaged install wants `/var/lib/mytv` and `/etc/mytv` (or the
  service user's home) rather than the checkout directory, and a migration note for households moving
  off a git checkout.
