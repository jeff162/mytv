# Flutter web build

The Flutter app's web build is the installed client on iPhone ([ADR-020](../decisions.md)). How it
differs from the native builds is in [architecture.md](../architecture.md#flutter-web-build). What is
left:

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
