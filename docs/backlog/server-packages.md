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

- Node, the built server (`npm run build:server`, one file in `dist-server/` that runs on plain Node,
  with `.env` read from where `MYTV_ENV_FILE` says), and its production `node_modules` with the matching better-sqlite3 prebuild.
  Node is bundled rather than taken from the distribution, because distributions lag (Debian 12 ships
  Node 18) and a bundled one is the version that was tested. better-sqlite3 ships `linux-x64` and
  `linux-arm64` prebuilds; there is none for 32-bit ARM, so a Pi needs 64-bit Raspberry Pi OS.
- The React build and the Flutter web build.
- Caddy ([below](#caddy)).
- A `mytv` command that says where the install and its data are and starts the server
  ([where things live](#where-things-live)).
- Its licenses, as the Electron packages carry them
  ([architecture.md](../architecture.md#desktop-app-electron)), plus Node's and Caddy's.

Built for x64 and arm64 by `npm run pack:server` (`scripts/packServer.js`), as a `.deb` named
`mytv-server` and a plain tarball for other distributions, both made from one staging folder; the
`.deb` with `dpkg-deb`, which the runners already have. Either architecture builds on any Linux
machine: Node and Caddy are fetched for the target, and better-sqlite3's npm package carries every
platform's binary, of which only the target's is kept. Another native package would need the same
treatment, and the build fails until it gets it. Both need the glibc their binaries were linked
against, which the build reads from them for the `.deb`'s `Depends`.

## Caddy

**The package bundles Caddy, and the server runs it.** Caddy is part of a household's setup
([ADR-023](../decisions.md)), because phones install the web build only from an HTTPS address, so the
package leaves it installed, configured and running rather than leave that to a guide.

- **Bundled:** the official release binary for the architecture, at a pinned version, checked against
  Caddy's published checksums. Not the distribution's `caddy` package: that starts its own
  `caddy.service` reading `/etc/caddy/Caddyfile`, so configuring it means writing into another
  package's config file, and its version is whatever the distribution carries. Caddy is Apache-2.0, and
  Go compiles its dependencies into the binary, so their notices are owed too.
- **Run by the server** as a child process when the install has a bundled `caddy`, with the config from
  `server/caddy.ts`: restarted if it exits, stopped when the server stops, and its output in the
  server's log (the journal, under systemd). The desktop app runs its Caddy with the same code
  ([laptop-provisioning.md](laptop-provisioning.md)), so the two setups cannot drift apart. The
  bundled config adds the global `skip_install_trust`, since the phones need to trust Caddy's root
  rather than the server, and adding it to the machine's store needs root; and it keeps Caddy's data
  in MyTV's data folder. `--caddyfile` leaves the global options out, because they would clash with
  those in a household's own Caddyfile.
- **Not a systemd service of its own.** A service of its own would be needed only for a port below
  1024, which a process that is not root cannot open. MyTV's HTTPS ports (`FLUTTER_WEB_HTTPS_PORT`,
  `HTTPS_PORT`) are above 1024, so Caddy runs as the server's user.
  Addresses always carry a port: 443 would give one without, but it is the port every other HTTPS
  service on the machine wants, and moving MyTV off it later would strand every install, since an
  install belongs to the address it was made from.
- **Each installation's Caddy is its own.** Its admin interface is a socket in its data folder rather
  than Caddy's default `localhost:2019`, so several installations on one machine (two desktop
  instances, a test server beside a real one) each run theirs, and a Caddy answering on that socket is
  this installation's, left over from a crash. A household's own Caddy is no obstacle unless it holds
  MyTV's ports; the log mentions it, since the household may rather add `--caddyfile`'s output to it
  and turn the bundled one off with `RUN_BUNDLED_CADDY=false`. Their choice.

## Where things live

| | `.deb` | Tarball |
| --- | --- | --- |
| Program | `/usr/lib/mytv`, with `/usr/bin/mytv` | the unpacked folder |
| Data (`mytv.db`, `cache/`, Caddy's data) | `/var/lib/mytv` | `$XDG_DATA_HOME/mytv` (`~/.local/share/mytv`), or `MYTV_DATA_DIR` |
| Settings | `/etc/mytv/mytv.env` | `.env` in the data folder |
| Runs as | a `mytv` system user the package creates | the user who printed the unit |
| Starts at boot | a unit the package installs and enables | the unit `--systemd-unit` prints |

- **The `mytv` command chooses** by where it runs from: from `/usr/lib/mytv` it is the `.deb`'s, and
  anywhere else it uses the home folder. So the service and a `mytv --caddyfile` typed in a shell read
  the same settings. It starts the server in the data folder, so the database, cache and Caddy's data
  land there by default and a relative path in the settings is read from there.
- **The tarball's unit starts the server through `mytv`** (`MYTV_COMMAND`), not the Node it ran with,
  since the command is what chooses the data folder, and names that folder (`MYTV_DATA_DIR`), since a
  service has no shell's `XDG_DATA_HOME`.
- **The `.deb`'s settings belong to root,** so the service cannot rewrite its own settings; a headless
  install has no Settings panel that would need to. The file is `root:mytv 0640`, since it holds API
  keys, so reading it takes `sudo mytv --caddyfile`. Its install script creates it from
  `.env.example` only when it is missing, rather than the package shipping it, because dpkg would
  put a shipped file's owner and mode back on every upgrade.
- **In the `.deb`, only the `mytv` user starts the server** (`MYTV_SERVICE_USER`). Started by hand as
  anyone else it would leave files the service cannot open; the print-and-exit options work for anyone
  who can read the settings, and `--systemd-unit` refuses, since the package installed its own.
- **Purging the `.deb` keeps `/var/lib/mytv`** and the `mytv` user that owns it, removing only the
  settings: the folder holds the household's database and the certificate authority every device
  trusts, and nothing could bring those back.
- **It conflicts with the desktop `.deb`** (`mytv`), which also runs a household server and links
  `/usr/bin/mytv` to the desktop app.
- **The tarball keeps everything in one folder outside the unpacked one,** so upgrading is replacing
  the unpacked folder, and backing up or moving an install is copying one folder. It is the same shape
  as the desktop app, which keeps its `.env` in its data folder.
- **The `.deb`'s unit comes from the same generator as `--systemd-unit`,** run when the package is
  built, so the two cannot disagree.
- **PM2 (`ecosystem.config.cjs`) stays for git checkouts,** which have Node and npm. A package needs
  nothing installed first, which PM2, itself an npm package, would undo.
- **Moving off a git checkout:** copy `mytv.db`, `cache/` and `.env` to where the package keeps them,
  and remove the PM2 entry. Goes in the setup guide.

## Command-line tools

Options on the server's entry point (`server.ts`, which the package's `mytv` command runs) that print
something and exit, without starting a server. A checkout reaches them through npm scripts. They are
printed rather than shipped as files to edit because every value in them is one the installation
already holds, and installing them needs root, which the server's user should not have. They go in
`server/commandLine.ts` beside `--caddyfile`
([architecture.md](../architecture.md#local-app-hosting-household-instance)).

- **`--systemd-unit`** (built, `server/systemdUnit.ts`; `npm run -s systemd-unit` in a checkout): the
  unit that starts the server at boot and restarts it after a crash. It runs the same Node, options
  and entry point the command ran with, from the same folder, as the user who printed it, and refuses
  to print when that user is root. Settings stay in `.env` rather than the unit.
- **`--certificate-fingerprint`:** the fingerprint of Caddy's root certificate, read from Caddy's admin
  interface, so a device's download can be checked against a reading that did not pass through a
  browser ([https-setup.md](https-setup.md#installing-the-certificate)). Print SHA-256 and SHA-1, because the
  Windows certificate viewer shows only SHA-1 (as *Thumbprint*). It also says whether it matches the
  fingerprint the server remembers ([https-setup.md](https-setup.md#when-caddys-certificate-changes)).

## Build order

Remove a step when it is done.

1. **The release workflow:** a job that runs `npm run pack:server` for x64 and for arm64 (one runner
   can build both) with the `flutter-web` job's build, and attaches the four files to the release.
   Then try the `.deb` on a Raspberry Pi: install, the service starting at boot, an upgrade, remove
   and purge.
2. **Docs:** `RUN_BUNDLED_CADDY` in the README and `.env.example`; what is settled here moves to
   `architecture.md`, and the migration note to the setup guide.
