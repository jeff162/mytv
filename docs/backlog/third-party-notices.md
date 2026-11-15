# Third-Party Notices in Packaged Builds

Most of the licenses of what MyTV ships (MIT, BSD, ISC, Apache) require their notice to travel with
every copy. The Electron packages and the Flutter web tarball are copies, so each must carry the license
text of the third-party code inside it, and MyTV's own `LICENSE`. Only what is shipped counts: a dev
dependency never reaches a user and needs no notice.

In the [work order](../flutter-parity.md#remaining-work) after profiles, because it is a gap in
packages that are already released.

## What each build carries today

- **Flutter web build.** Covered. Flutter writes every pub package's and the engine's license into
  `assets/NOTICES` in each build, and the app's View licenses button shows it. The release tarball adds
  MyTV's `LICENSE` beside it.
- **Electron and Chromium.** Covered. electron-builder adds `LICENSE.electron.txt` and
  `LICENSES.chromium.html` beside the executable.
- **React app (`dist/`).** Not covered. Its packages are minified into the bundle, which strips the
  comments that would have carried their notices.
- **Server dependencies.** Not covered in a readable form. `vite.config.ts` keeps every entry in
  `dependencies` out of the Electron main bundle, so electron-builder copies that production tree into
  `app.asar` as `node_modules`. Most packages' license files are in there, but a user cannot read the
  asar, and a package that ships no license file is silently missing.
- **MyTV's own `LICENSE`.** Not in the Electron packages: the `files` list leaves it out.

## Plan

- **The React half from the bundle.** Port luma's Vite plugin (`frontend/scripts/thirdPartyNotices.js`
  in the luma repository). It lists the packages whose modules actually reached the bundle, copies each
  package's own license file, and fails the build when a package has none and no supplied text exists in
  `scripts/license-texts/<name>.txt` (whose leading `#` lines say where the text came from). Failing is
  the point: a package left out is one the build is out of compliance with, and nothing else would say
  so.
- **The server half from the installed tree.** The server's dependencies are not bundled, so they come
  from walking the production dependency tree electron-builder copies, with the same rule for a package
  without license text.
- **Trim `dependencies` first.** Browser-only packages (react, motion, lucide-react and others) sit in
  `dependencies`, so they are bundled into `dist/` and also copied into the package as `node_modules`
  that nothing loads. Moving them to `devDependencies` shrinks both the package and the server's
  notices. Check that nothing on the server imports them.
- **Beside the program as well as inside it.** Ship the combined notices and `LICENSE` next to the
  executable (`extraResources` or the package root), like the Chromium file. Someone whose download
  will not launch still received a copy and is still owed its licenses, and license scanners look
  there, not in the app.

The [server packages](server-packages.md) add Node's own `LICENSE`, which covers what Node bundles, and
Caddy's if it is bundled.
