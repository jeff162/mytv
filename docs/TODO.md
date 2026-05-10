# MyTV To-Do List

This document tracks pending tasks, known issues, and future enhancements for the MyTV project. Future agents should review this file when starting new major tasks and add to it when deferring non-critical work.

## Pending Tasks

- [ ] **App Icons (Electron / PWA)**: Create and configure proper app icons for the Electron desktop builds and the PWA manifest. Currently, the default Electron icon is used during the packaging process. We need to create an `icon.png`, `icon.icns`, and `icon.ico` in a `build/` directory for `electron-builder` to automatically pick up.

- [ ] **Test framework**: There is no test setup. For an app this size — with crypto in the share bundle, a versioned migration system, and an offline replay queue — a Vitest setup with a handful of repository-level tests would catch a lot. Suggested first targets:
  - `database-migrations.ts` — especially the v5 split-account/profile path and the v6 `contacts.profileId` rename, since those touch existing rows.
  - `server/services/share.ts` — `encryptBundle` / `parseEnvelope` / `decryptBundle` round-trip including the candidate-secret iteration.
  - `src/lib/utils.ts` — `parseTmdbData` normalization and `getWatchProgress` against fixture TMDB blobs.
  - `server/updateClause.ts` — `buildUpdateClause` allow-list filtering, including the dropped-keys console.warn path.

  Outstanding from the May 2026 code-review pass; deferred while the electron branch was in flight.

- [ ] **AuthContext profiles fallback narrower than before**: Pre-code-review, `AuthContext.fetchProfiles` fell back to a private `mytv_profiles_cache` localStorage entry on **any** failure (timeout, 5xx, parse error). Post-migration, `api.getProfiles()` only falls back via the shared `mytv_fallback_/api/profiles` cache, which kicks in only when `navigator.onLine === false` or the server returns a 504. On other server errors the call now throws and AuthContext sets `profiles = []`. Rare in practice — the household-LAN deployment basically never hits "server reachable but failing" — but worth knowing if it surfaces. Cleanest fix would be a `cacheOnError: true` option on `fetchWithAuth` so the broader fallback can be opted into per-call. Surfaced during item #5 of the May 2026 review; deferred as low-priority.

- [ ] **Optional HTTPS support for LAN / iOS PWA offline**: iOS Safari refuses to register a service worker over HTTP except on `localhost`. That blocks the only path to a real offline experience for phones hitting a household instance via `http://mytv.local:3000` — when the user swipe-discards the Safari page and reopens it while the server is down, Safari shows its native "can't connect" error instead of the cached app shell. (See *Symptoms* below for how this manifests.) Fix is to serve HTTPS, which means the user supplies a cert. Should be opt-in so a fresh `npm install && npm run dev` keeps working with no setup, and so Electron's bundled-server scenario keeps loading its window over `http://localhost:PORT` without cert plumbing.

  **Symptoms today**

  - App open + server goes offline → "Offline Mode" banner shows; in-memory state keeps working.
  - Switch to another iOS app and back → still works (WebKit page is alive).
  - Swipe-discard the Safari page, reopen offline → "Safari can't open the page because it couldn't connect to the server." Sometimes Safari's HTTP cache opportunistically serves something recent, which is why it's described as "works inconsistently."

  **Server changes**

  - Read `HTTPS_CERT_PATH`, `HTTPS_KEY_PATH`, and `HTTPS_PORT` (default `3443`) from `.env`.
  - When both cert vars are set and the files are readable: spin up an additional `https.createServer(...)` listener on `0.0.0.0:HTTPS_PORT` alongside the existing HTTP listener. Don't drop HTTP — Electron's window relies on HTTP-on-localhost being a Chromium secure context.
  - When unset or the files are missing: log a friendly "running HTTP only — see README for HTTPS setup" hint and behave exactly like today.
  - On startup, log both URLs separately if dual-listening, with the HTTPS one flagged for phone use.

  **mDNS / advertisement**

  - `server/mdns.ts` should advertise the HTTPS port when HTTPS is active. Bonjour publish takes a single port, so either swap to HTTPS-only when configured or publish two services (`_http._tcp` and `_https._tcp`).
  - The startup banner (`📡 Local network discovery active: http://mytv.local:3000`) should show the right scheme.

  **Electron**

  - No code changes required. Electron continues loading `http://127.0.0.1:PORT`. `localhost` is a Chromium secure context regardless of HTTPS, so SW registration in the desktop window keeps working.
  - The "share these URLs to phones" UI in the Electron app should show the HTTPS URL when HTTPS is configured. (One-line change in whatever component prints those URLs.)

  **Cert generation — three documented paths**

  Do **not** ship a cert or a CA in the repo. Every install gets its own key. Provide a helper script (`scripts/setup-cert.sh`) that wraps the simplest path (mkcert) and prints the resulting `HTTPS_CERT_PATH` / `HTTPS_KEY_PATH` lines for the user to drop into `.env`. The script should:

  - Detect / install mkcert via the local package manager (apt/brew) — print install instructions if missing rather than auto-installing.
  - Run `mkcert -install` (idempotent) to set up the local CA.
  - Generate a cert covering `localhost`, `127.0.0.1`, the configured `MDNS_NAME.local`, and any LAN IP discovered via `getLocalIp()`. Multi-SAN so one cert covers all the names a household instance answers to.
  - Write the cert + key to `./certs/` (gitignored) and emit the env-var lines to copy.

  README should document all three paths so users can choose:

  1. **mkcert + local CA** (the helper script). Trust the CA on each device once. ~3 min on iOS via profile install. Cert lifetime ~2 years.
  2. **Real domain + Let's Encrypt via DNS-01.** No device-side trust needed. Requires owning a domain and a DNS provider with API support. Auto-renew every 60 days via certbot/Caddy/lego. The domain's A record points at the LAN IP; the server doesn't need public reachability — DNS-01 validates via DNS TXT record only.
  3. **Tailscale.** Tailscale issues real Let's Encrypt certs for tailnet hostnames automatically. Each device joins the tailnet (iOS app fine). Zero cert management on the server side. Costs nothing for personal use.

  **`.env.example`**

  Add commented-out entries:

  ```env
  # Optional HTTPS — required for iOS PWA offline support over LAN.
  # See README "HTTPS setup" for cert generation. Without these, the
  # server runs HTTP only and iOS Safari won't register the SW.
  # HTTPS_CERT_PATH=./certs/cert.pem
  # HTTPS_KEY_PATH=./certs/key.pem
  # HTTPS_PORT=3443
  ```

  **Edge cases worth noting at implementation time**

  - On cert renewal, the server has to reload the cert. Either watch the file with `fs.watch` and recreate the HTTPS server on change, or just document "restart the server after renewing." Latter is simpler and acceptable for a 90-day Let's Encrypt cycle.
  - HSTS header: only enable when the cert is publicly trusted (Let's Encrypt path). For mkcert, omit — HSTS would brick the site if the user later disabled HTTPS.
  - HTTP-to-HTTPS redirect: optional, gate on a separate env var. Default off so HTTP-only deployments keep working.
  - The Electron-built installers (Mac/Windows) bundle the server. They probably shouldn't try to set up certs themselves; their localhost-HTTP path is fine.

  Surfaced during the post-code-review hardening pass on iOS PWA offline behavior.

  **Stretch: in-app cert generation flow**

  After the basic dual-listen + cert helper script lands, a nicer UX would be a "Set up HTTPS" button in Settings that:

  1. Calls a new server endpoint (e.g., `POST /api/https/setup`, gated by `authMiddleware`) which generates a CA + server cert in-process via `node-forge` or `selfsigned` — no mkcert binary required. Cert covers `localhost`, `127.0.0.1`, `MDNS_NAME.local`, and the result of `getLocalIp()`. CA key written 0600 to `./certs/ca-key.pem`; cert + key for the server written to `./certs/cert.pem` / `./certs/key.pem`.
  2. Hot-binds a new `https.createServer(...)` listener on the configured port. The HTTP listener stays up, so the in-progress session isn't broken. Subsequent reloads from any client land on whichever URL they navigate to.
  3. Convention-over-env: when `./certs/cert.pem` and `./certs/key.pem` exist, the server uses them on next start regardless of `HTTPS_CERT_PATH` being set. The env vars stay as optional overrides for users who want certs in a different location.
  4. Exposes `GET /api/https/ca` returning the CA root as a `.mobileconfig` profile (correct MIME type) so iOS shows the install-profile flow on tap. Per-device the user still has to walk through Settings → General → VPN & Device Management → install, then Certificate Trust Settings → enable. That's an Apple policy, not something the server can bypass.
  5. Settings UI shows post-generation instructions with a per-device "Download CA cert" link. Done once per device, then forgotten.

  Authorization: cert generation must be gated. Currently `authMiddleware` trusts any LAN client when `AUTHORIZATION_REQUIRED` is unset, which is too lax for this — a hostile LAN visitor could re-issue and effectively brick HTTPS for the household. Either require an admin secret (one-time prompt on first setup) or refuse to regenerate when a cert already exists (regenerate-only-if-empty pattern).

  Security caveat to document in README: a CA key on the household server means a server-compromise lets the attacker mint trusted certs for any hostname on devices that trust this CA — including `google.com` etc., enabling MITM if they can also influence DNS. Modern browser Certificate Transparency checks reduce but don't eliminate this. Same trade-off as running mkcert manually; just more visible because the server code does it. Acceptable for a household-LAN setup with physical-trust assumptions; recommend the Let's Encrypt path instead for less-trusted deployments.

  **CA-key handling: destroy after issuance**

  The running server only needs `cert.pem` + `key.pem` (the server cert and the server's private key) for ongoing HTTPS. The CA private key is needed only at *issuance* time — for the initial cert. After that, it has no further role for this use case: a household instance is one server, not a fleet, so we never need to issue more certs from the same CA.

  So the in-app flow should generate the CA in memory, sign the server cert with it, write only the server cert + key to disk, and **discard the CA key immediately**. It never gets persisted. The CA root *certificate* (public — the one users install on phones) stays around so the chain remains verifiable, but the *private key* is gone.

  Renewal / regeneration when the cert expires (or when the user wants to rotate) is then a clean "start over": generate a fresh CA + server cert, install the new profile on each device, optionally remove the old expired profiles from device Settings → Profiles. Old CAs that accumulate on devices are harmless once expired.

  Why this is the right model for this use case:

  - "Issue more certs from the same CA" essentially never comes up for a household instance — one server, one cert, full lifecycle.
  - Worst-case server compromise can't mint new certs without first generating a new CA, which would force re-trusting on every device — visible to the user.
  - Implementation is simpler: no "upload existing CA" UI, no persistent CA key file, no key management at all.
  - Pick a long server-cert lifetime (5–10 years is fine for a household self-signed root — public CAs cap at ~13 months because they handle revocation, but trust here is local). Re-trusting on every family device once a decade is acceptable friction.

  This is strictly more conservative than mkcert's default UX, which keeps the CA key in `~/.local/share/mkcert/rootCA-key.pem` on the install machine and offers no rotation flow. Discard-immediately means there's no CA key to leak.
