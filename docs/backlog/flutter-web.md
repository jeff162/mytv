# Flutter web build

The Flutter app's web build is the installed client on phones. How it
differs from the native builds is in [architecture.md](../architecture.md#flutter-web-build). What is
left:

## Smaller gaps

- **First open of each screen is slow.** Flutter prepares each screen's drawing the first time it is
  shown. Measure on an iPhone before deciding whether anything is worth doing.
