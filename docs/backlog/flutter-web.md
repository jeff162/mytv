# Flutter web build

The Flutter app's web build is the installed client on iPhone ([ADR-020](../decisions.md)). How it
differs from the native builds is in [architecture.md](../architecture.md#flutter-web-build). What is
left:

## Serve it from the household server

Today a household builds it (`npm run build:flutter-web`), copies `clients/flutter/build/web` to the
server machine, and adds a Caddy site that serves those files and passes `/api` to MyTV:

```text
<host>.home.arpa:3002 {
        tls internal
        handle /api/* {
                reverse_proxy localhost:3000
        }
        handle {
                root * /srv/mytv-flutter-web
                header Cache-Control "no-cache"
                file_server
        }
}
```

The `Cache-Control` line makes the browser check with the server before reusing a file. An unchanged
file comes back as a 304, so the check costs little. Without the header, Safari guesses how long a file
stays fresh from its age and can keep using an old `main.dart.js` for hours after a new build is copied
in. The service worker (`web/sw.js`) fetches through that same browser cache, so its network-first
fetch does not get around the problem.

The build cannot be made on the server itself when that is a small machine: a Raspberry Pi 3 does not
have the memory. Having MyTV serve the build would remove the copy and the extra site:

- **Its own port.** The React app's service worker controls every page of its address, so the web build
  needs a separate address (another port) to install as a separate app with its own service worker.
- **Shipped built.** Releases would carry the built files, so a household never needs Flutter. Decide
  whether the Electron package carries them too.
- **Still HTTPS.** Caddy would pass both ports through; MyTV's own HTTP port is not enough for an
  installed app to open offline.

## Confirm on devices

- **Storage over time.** Whether iOS keeps a Home Screen app's storage through weeks of disuse. If it
  does not, ask for persistent storage (`navigator.storage.persist()`), and failing that, say so in the
  app, since an unsynced change would be lost.
- **Coming back from the background.** Whether the app reloads or shows a blank screen after the phone
  has been in other apps for a while.
- **Android.** The same build in Chrome on Android, and Caddy's certificate there (Chrome trusts a
  user-installed root; apps do not).

## Smaller gaps

- **First open of each screen is slow.** Flutter prepares each screen's drawing the first time it is
  shown. Measure on an iPhone before deciding whether anything is worth doing.
- **Household sources start off.** Every new device starts opted out ([ADR-007](../decisions.md)), and
  installing the web build makes a new device. Decide whether an install served by the household server
  should start opted in.
