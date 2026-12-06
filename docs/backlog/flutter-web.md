# Flutter web build

The Flutter app's web build is the installed client on phones ([ADR-020, ADR-023](../decisions.md)). How it
differs from the native builds is in [architecture.md](../architecture.md#flutter-web-build). What is
left:

## Smaller gaps

- **First open of each screen is slow.** Flutter prepares each screen's drawing the first time it is
  shown. Measure on an iPhone before deciding whether anything is worth doing.
- **Household sources start off.** Every new device starts opted out ([ADR-007](../decisions.md)), and
  installing the web build makes a new device, including the same app opened in another browser.
  Decide whether an install served by the household server should start opted in. Proposed: start
  opted in when the device has no sources of its own yet, since the opt-in exists to keep a device's
  own sources from being merged and a new install has none; a device with sources still starts off.
