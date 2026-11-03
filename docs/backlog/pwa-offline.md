# Offline web app (PWA)

The web app installs as a PWA and has offline pieces (a service worker, cached reads, a queue of writes;
see _Progressive Web App_ in [architecture.md](../architecture.md)), but offline use on phones and
tablets was handed to the Flutter app instead. The reason recorded in
[local-first-sync.md](local-first-sync.md) is that PWA caching was brittle, especially on iOS. That
judgement has been questioned: it may have been a bug rather than a limit of the platform. Settle it
first, because whether the PWA should work offline decides whether the sharing work below is worth
doing.

## Is offline PWA use workable?

What the history shows:

- `dabf33d` (2026-05-07) fixed a blank screen when opening the PWA offline (`src/sw.ts`).
- `4f8b4e4` (2026-05-27) added HTTPS support "to get PWA working on iOS": a certificate setup script,
  an HTTPS server option and an in-app setup flow.
- `0275ae0` (2026-06-21), the first pass at the standalone Flutter app, removed the HTTPS support. The
  server is plain HTTP today.

The recorded difficulties are local CA trust, exact hostnames, Home Screen install state and
service-worker caching. To check, against current platform documentation rather than memory:

- Browsers only run service workers in a secure context (HTTPS, or `localhost`). If that holds, a phone
  opening `http://<name>.local` gets no service worker at all, so the PWA cannot open offline on any
  phone or tablet today, whatever the bug was.
- A service worker and its caches belong to one origin, so `mytv.local`, `<MDNS_NAME>.local` and an IP
  address are three separate installs with separate caches.
- iOS keeps a Home Screen app's storage apart from Safari's, and may clear storage for sites not used
  for a while. Which of these applies to an installed app?
- Whether the failure seen on iOS reproduces over HTTPS with a trusted certificate. If it does, it is
  a bug to find; if not, the cost is certificate setup on every device.

Outcome wanted: either a short list of what the PWA needs to work offline (and what each device has to
do), or the evidence that it cannot be made reliable, recorded in `decisions.md`.

## Sharing codes offline in the web app

Flutter makes and imports share codes on the device, so they work offline. The web app sends both to
the server, so neither works offline. This was so before the share secret moved to the profile
(`4b31395`): the browser kept the secret but the server did the encryption. Moving the secret to the
profile was right, because each browser had made up its own and friends could not read codes from a
second browser or from Flutter. The server stays the owner of the secret.

If the PWA is to work offline, the work splits in two:

- **Making a code offline.** Keep a copy of the profile's secret in the browser, fetched once like
  Flutter's `ProfileShareSecretStore`, and encrypt in the browser with WebCrypto (AES-256-GCM).
  `test/fixtures/share-bundle.json` already pins the format both sides must produce. Moderate.
- **Importing a code offline.** Larger. It needs the friends' secrets, which the cached contacts list
  holds, and it writes recommendations and receipts. The web's offline queue only replays HTTP
  requests, and no route writes a receipt by itself, so this means porting Flutter's
  `ShareImportService` rules to the browser plus queued writes for its results.

Until then, the web's import queues an offline request instead of refusing it: a preview while offline
is queued for no purpose, and a confirm after the connection drops reports "Imported 0 shows" and
imports later, with a failure on replay silently dropped. Refusing offline (`queueOffline: false` on
`importShareBundle`, with the "Can't reach the MyTV server" message) is the small fix if this work
stays deferred.
