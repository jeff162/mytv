# Offline web app (PWA)

The web app installs as a PWA and has offline pieces (a service worker, cached reads, a queue of writes;
see _Progressive Web App_ in [architecture.md](../architecture.md)). On iPhone it is the installed
client, and it aims at the Flutter app's core capabilities offline: watching, reviewing and adding
shows, and sharing with friends ([ADR-020](../decisions.md)). Offline use on phones had been left to
Flutter because PWA caching seemed brittle on iOS; served over HTTPS, it works (below). The work in the
later sections is what the PWA still needs to reach that core offline.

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

Evidence so far (reported 2026-11-06): served over HTTPS through a Caddy reverse proxy, the installed
PWA opens and runs on an iPhone on the home network, over Tailscale, and with no connection at all.
That supports the secure-context explanation: over HTTPS the service worker runs, on iOS too. The
hostname problem was solved by using one name that resolves both on the home network and over
Tailscale: the firewall's DNS serves the `home.arpa` domain, so `<host>.home.arpa` works from both,
and the phone has a single install. Caddy issues the certificate from its built-in authority, whose
root certificate was installed on the iPhone and given full trust; see
[https-setup.md](https-setup.md) for both working setups. Still to confirm: Android.

Outcome wanted: either a short list of what the PWA needs to work offline (and what each device has to
do), or the evidence that it cannot be made reliable, recorded in `decisions.md`.

## Sharing codes offline in the web app

Flutter makes and imports share codes on the device, so they work offline. The web app sends both to
the server, so neither works offline. This was so before the share secret moved to the profile
(`4b31395`): the browser kept the secret but the server did the encryption. Moving the secret to the
profile was right, because each browser had made up its own and friends could not read codes from a
second browser or from Flutter. The server stays the owner of the secret.

The work splits in two:

- **Making a code offline.** Keep a copy of the profile's secret in the browser, fetched once like
  Flutter's `ProfileShareSecretStore`, and encrypt in the browser with WebCrypto (AES-256-GCM).
  `test/fixtures/share-bundle.json` already pins the format both sides must produce. Moderate.
- **Importing a code offline.** Larger. It needs the friends' secrets, which the cached contacts list
  holds, and it writes recommendations and receipts. The web's offline queue only replays HTTP
  requests, and no route writes a receipt by itself, so this means porting Flutter's
  `ShareImportService` rules to the browser plus queued writes for its results.

Until then, the web refuses to open a code offline: the Import panel says importing needs a
connection (a friend invite still works), and a code pasted anyway is refused, not queued.

## A database in the browser

The web app's offline support replays saved HTTP requests and shows the last answer saved for each list
(see _Progressive Web App_ in [architecture.md](../architecture.md)). Flutter keeps its own database on
the device and syncs operations with the server. For the PWA to match Flutter's core offline
([ADR-020](../decisions.md)), the browser likely needs the same shape. Patched so far: adds and edits
show at once and are written into the saved lists, so a reload offline keeps them. What the current
model still cannot do:

- **Anything the server works out.** Accepting a recommendation offline removes it but creates no
  show until the server runs the queued accept; a source added offline is not listed; server-side
  effects of a request (deleting a source, a restore) are not reflected until the next load.
- **Conflicts.** A queued request is replayed as is, so the browser learns about a stale-version
  refusal or another device's change only by reloading, and undo after a sync depends on the replay
  order.
- **Room.** The saved lists live in `localStorage`, which browsers cap at a few megabytes per site, and
  shows carry their TMDB details, so a large library can fill it; a full write is skipped with a
  warning, leaving the change on screen but not saved.

Direction to explore: keep shows, sources, recommendations and friends per profile in IndexedDB, read
the pages from it, and record each change there together with a sync operation (the offline queue
already gives each request an operation id and device id), then push and pull through the server's
sync routes as Flutter does, rather than replaying REST requests. One sync model for both clients would
also let the shared fixtures cover the browser's local rules. Open questions: how much of Flutter's
local rules to port to the browser (or share as data-driven fixtures), how to move from the saved lists
and queue without losing unsent changes, and whether iOS keeps a Home Screen app's IndexedDB as
reliably as its `localStorage` (see the first section).

## TMDB lookups without the server

The web app reaches TMDB only through the server, which holds the key, so with the server unreachable
Add Show has no search and the Add Recommendation form has no suggestions; titles can still be typed
and saved. Flutter calls TMDB directly with its own key and has neither gap. The web could do the same
when the server cannot be reached but the internet can (away from home with Tailscale off, say):

- **The key.** Fetch it once from `GET /api/tmdb/client-key`, which answers only when the server sets
  `PROVIDE_TMDB_KEY_TO_CLIENTS=true` (see
  [key provisioning](../architecture.md#tmdb-key-provisioning-for-native-clients)), and keep it in
  browser storage. Any script on the page can read it there; for a read-only TMDB key the realistic
  risk is someone using the household's TMDB quota.
- **One TMDB module for server and browser.** Move `server/services/tmdb.ts` (search, details with
  episode dates, providers) into code both can run, rather than writing a second copy in the browser
  that drifts from it.
- **Browser access.** Confirm that TMDB's API accepts requests made from a browser page (CORS) before
  starting.
- **Results while offline.** A show or recommendation added from these results is an ordinary change
  saved for later, carrying its TMDB data. Airplane mode reaches neither the server nor TMDB, so manual
  entry stays the fallback there.

Needed for adding shows with search offline, part of the PWA's core (ADR-020). Best done alongside the
[TMDB usage](tmdb-usage.md) project, which reshapes the same server code.
