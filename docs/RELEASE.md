# Release and Distribution Checklist

This document is a release checklist for the current server/web application,
Electron packaging, and the evolving Flutter-native client. It is intentionally
conservative: a checkbox only means the item was considered for the release,
not that every distribution channel is already automated.

## Scope and versioning

- [ ] Confirm the intended release scope: server/web, Electron package,
  Flutter build, or a combination.
- [ ] Update the root `package.json` version.
- [ ] Run `npm run gen:flutter-metadata` after changing root product metadata.
  This updates Flutter's checked-in version constants and copies the root
  PolyForm license into `clients/flutter/assets/legal/LICENSE`.
- [ ] Review the generated Flutter metadata and bundled license asset.
- [ ] Commit the version bump, then tag that commit `v<version>` and push the
  tag. Both About screens show a build stamp from `git describe`
  (`scripts/build-stamp.js`), which counts commits since the newest tag, so
  without the tag later builds can't show how far past the release they are.
- [ ] Confirm the root README and in-app About information describe the release
  accurately.
- [ ] Record notable migrations, compatibility requirements, and user-visible
  behavior changes in release notes.

## Quality checks

- [ ] Run `npm run lint`.
- [ ] Run `npm test` (also enforced by CI before release builds).
- [ ] Run `npm run build`, then start the built server and check normal web
  navigation.
- [ ] From `clients/flutter`, run `dart format lib test`, `flutter analyze`,
  and `flutter test`.
- [ ] Run relevant manual cases from [sync-scenarios.md](sync-scenarios.md),
  especially profile joining, ordinary watched sync, an offline queue, and
  rejected/stale progress recovery.
- [ ] Compare affected Flutter workflows with the web product
  using [flutter-parity.md](flutter-parity.md).

## Server and Electron packaging

- [ ] Verify `.env.example` includes every new server environment variable and
  leaves sensitive values blank.
- [ ] Verify a fresh server creates or migrates its SQLite database correctly.
- [ ] Back up a representative existing `mytv.db` and verify that startup
  migrates it without data loss.
- [ ] Verify expected server startup URL, mDNS hostname, friendly server name,
  and `_mytv._tcp` advertisement in household mode.
- [ ] Build the target package on its target operating system:
  `npm run pack:mac`, `npm run pack:win`, or `npm run pack:linux`.
- [ ] Launch the packaged Electron app and verify its database/cache location,
  static web serving, configuration loading, and server-control window.
- [ ] Verify the packaged app serves the Flutter web build on
  `FLUTTER_WEB_PORT` (its startup log names the folder it serves), and that
  the release carries `mytv-flutter-web-<version>.tar.gz`. The release
  workflow builds both from one Flutter web build; `npm run pack:flutter-web`
  makes the same tarball locally.
- [ ] Check that two packaged instances cannot silently share a database, port,
  or mDNS name.
- [ ] Verify the release carries the headless Linux server packages for x64 and
  arm64: `mytv-server-<version>-linux-<arch>.tar.gz` and
  `mytv-server_<version>_<amd64|arm64>.deb`, built by the release workflow's
  `server-packages` job (`npm run pack:server` locally).

## Flutter build readiness

- [ ] Confirm the target Flutter SDK and platform toolchain are installed.
- [ ] Confirm the Flutter app starts without a development `.env` file.
- [ ] Confirm the About screen shows the generated product version, the build
  stamp, the bundled PolyForm license, and inherited Flutter licenses.
- [ ] Verify a fresh install can create a standalone profile and can instead
  discover or manually connect to a household server.
- [ ] Verify an existing configured install resumes its active profile without
  returning to setup.
- [ ] Build the intended target through the npm wrapper, for example
  `npm run build:flutter -- linux --release`. It passes the build stamp (see
  `scripts/build-stamp.js`) as `--dart-define=MYTV_BUILD`; a plain
  `flutter build` leaves About showing `Build: unstamped (dev)`.
- [ ] Test the resulting bundle outside the Flutter development runner, paying
  particular attention to SQLite persistence, network permissions, mDNS,
  secure storage, and server connection configuration.

## Distribution-specific preparation

These items are preparatory. App Store and Google Play publishing are possible
future distribution paths, not a completed release pipeline.

- [ ] Establish platform-specific application IDs, signing certificates, and
  store metadata.
- [ ] Verify the PolyForm Noncommercial license and any third-party notices are
  appropriate for the intended channel and legal arrangement.
- [ ] Confirm privacy disclosures accurately describe local storage, optional
  household-server traffic, and TMDB usage.
- [ ] Define update, rollback, support, and data-migration expectations before
  distributing a build that may outlive a development environment.

## Final release record

- [ ] Tag and publish only after the above checks are complete.
- [ ] Preserve built artifacts and the source revision used to create them.
- [ ] Note database migration version and Flutter metadata generation in the
  release record.
- [ ] State known limitations plainly, especially Flutter parity rows marked
  `partial`, `missing`, or `deferred`.
