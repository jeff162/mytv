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

- [ ] **Watched-set model + TVmaze fallback + cross-provider reconciliation**: Three changes that share a root cause — TMDB's `currentSeason`/`currentEpisode` position counter is brittle in three real-world cases the app currently handles badly:

  1. A surprise special drops between seasons (The Bear 2026: TVmaze lists as S5E1, IMDb lists as S4E11, TMDB hasn't surfaced it yet at the time of writing).
  2. A user wants to watch a special mid-season without redirecting their "Up Next" pointer.
  3. TMDB eventually catches up and re-numbers, silently shifting what "S5E1" refers to.

  The position model can't represent (1)–(3) cleanly. A watched-set model can.

  **Watched-set data model**

  New table `watched_episodes`:

  ```sql
  CREATE TABLE watched_episodes (
    id TEXT PRIMARY KEY,
    userId TEXT NOT NULL,
    profileId TEXT NOT NULL,
    showId TEXT NOT NULL,
    seasonNumber INTEGER NOT NULL,
    episodeNumber INTEGER NOT NULL,
    -- Stable cross-provider key when available. IMDb episode IDs are
    -- the closest thing to a universal episode identifier; TMDB
    -- exposes them via /tv/{id}/season/{n}/episode/{m}/external_ids,
    -- TVmaze via the episode's externals.imdb. Brand-new episodes
    -- often lack one until IMDb's editors process the show.
    imdbEpisodeId TEXT,
    -- Provider that surfaced this episode at watch-time. Used during
    -- reconciliation to decide which numbering to trust.
    sourceProvider TEXT NOT NULL,   -- 'tmdb' | 'tvmaze'
    airDate TEXT,
    title TEXT,
    watchedAt DATETIME DEFAULT CURRENT_TIMESTAMP,
    UNIQUE (showId, seasonNumber, episodeNumber)
  );
  CREATE INDEX idx_watched_episodes_show ON watched_episodes (showId);
  CREATE INDEX idx_watched_episodes_imdb ON watched_episodes (imdbEpisodeId) WHERE imdbEpisodeId IS NOT NULL;
  ```

  `currentSeason`/`currentEpisode` on `shows` become **derived** state, computed from the watched-set and the show's regular-season episode list:

  ```text
  Up Next = min(season+episode) of regular-season episodes (season > 0) NOT in watched-set
  ```

  Specials (season 0) and named-but-non-regular seasons are excluded from "Up Next" by default. A future per-user toggle can change that.

  **Migration**

  Migration v9 seeds `watched_episodes` from existing `currentSeason`/`currentEpisode`: for each show row, every regular-season episode `(season, episode)` where `season < currentSeason OR (season === currentSeason AND episode <= currentEpisode)` is inserted. `sourceProvider = 'tmdb'`; `imdbEpisodeId` left NULL (a background backfill job can hydrate it later).

  Existing `currentSeason`/`currentEpisode` columns stay on `shows` for backward compatibility with the optimistic-update path and as a fast-path cache, but the server recomputes them from `watched_episodes` on every read so they can't drift. Server-side helpers in `server/services/watched.ts`:

  - `getNextEpisode(profileId, showId)` → `{ season, episode }` or `null` if caught up
  - `getWatchedProgress(profileId, showId)` → `{ aired, watched, unwatched }`
  - `markEpisodeWatched(profileId, showId, { season, episode, sourceProvider, imdbEpisodeId? })` — idempotent INSERT OR IGNORE
  - `markWatchedThrough(profileId, showId, { season, episode })` — bulk insert every regular episode at or before this position

  **Client helper rewrites in `src/lib/utils.ts`**

  - `getNextEpisodeString` — read from `show.watched` (a new field on the API response) instead of incrementing `currentEpisode`
  - `getWatchProgress` — `aired - watched.length` instead of position arithmetic
  - `isFullyWatched` — `unwatched === 0 && status !== 'Returning Series'`
  - `hasNewContent` — true when `aired > watched.length` (modulo the existing notification-fatigue caveats)
  - `markWatched` in `LibraryContext` — adds one episode rather than mutating position

  **Update-progress modal: two-action picker**

  Today: pick a `(season, episode)` and Save sets `currentSeason`/`currentEpisode`.

  After: same picker, two buttons:

  - **Watched up to here** (preserves today's semantic — every regular-season episode at or before this becomes watched)
  - **Just this one** (additive — marks only the picked episode watched, doesn't touch the rest)

  Default highlighted button stays "Watched up to here" so the 95% case is one decision-point.

  The main "Watched" button on WatchNow rows keeps doing exactly what it does today (mark next-in-sequence), so the muscle-memory flow doesn't change.

  **TVmaze advance scout**

  Once watched-set lands, TVmaze becomes a useful tipster for the "TMDB hasn't caught up" case. Background job (weekly is enough — caught-up users aren't impatient):

  - For each show where `status === 'caught-up' AND lastAiredDate within 24 months`:
    - Resolve the show's IMDb ID (from `tmdbData.external_ids.imdb_id`; backfill via `/tv/{id}/external_ids` if missing).
    - Query TVmaze `GET /lookup/shows?imdb=tt...` → `_embed=episodes` or follow-up `/shows/{id}/episodes`.
    - For each TVmaze episode whose air date is in the past and whose `(seasonNumber, episodeNumber)` is not already in `watched_episodes` AND not already known to TMDB's seasons array: insert a row into a new `tvmaze_known_episodes` table (or just bump `lastAiredDate` to trigger the existing "new content" badge with a flag indicating provider).
  - Surface in the new-content badge as `New ep available (TVmaze)` so the user knows it's not yet TMDB-confirmed.

  TVmaze API requires no key and has no published rate limit, but the README's "do not abuse" line warrants weekly rather than daily.

  **Cross-provider reconciliation**

  When TMDB eventually lists an episode that TVmaze already surfaced, reconciliation runs (during the daily TMDB refresh):

  1. For each TVmaze-sourced episode in `watched_episodes` for this show, look up its IMDb ID in TMDB's season-episode list (TMDB exposes IMDb IDs per episode via `external_ids`).
  2. If a match is found at a **different** `(seasonNumber, episodeNumber)` than the TVmaze record stored — i.e. numbering shifted (The Bear special: TVmaze S5E1 → TMDB S4E11 or S0E5) — **do not silently re-map**. Surface a per-show prompt: "TMDB has reorganized episodes for *The Bear*. You marked S5E1 (TVmaze: *Gary*) watched — TMDB now lists this as S4E11. Apply TMDB's numbering? [Apply / Keep TVmaze numbering]". On Apply, update the row's `seasonNumber`/`episodeNumber` and flip `sourceProvider` to `'tmdb'`.
  3. If no IMDb ID is available on either side, fuzzy match on air-date (±2 days) + title similarity. If multiple candidates, surface the prompt.
  4. If no match found at all, leave the TVmaze row in place — TMDB still hasn't caught up.

  Treat TMDB as source of truth when it agrees; treat TVmaze as advance rumor when it doesn't. The prompt is the only thing that resolves an ambiguity, and it's small and infrequent enough to be acceptable UX rather than silent breakage.

  **Rollout sequencing**

  Do this in three PRs so each is reviewable:

  1. **Schema + helpers**: Migration v9, `server/services/watched.ts`, helper rewrites in `utils.ts`, derived `currentSeason`/`currentEpisode` on read. Tests for the helpers (the test-framework TODO above is a prerequisite to land cleanly). UI keeps using `currentSeason`/`currentEpisode` as before.
  2. **Update-progress modal**: two-action picker, plus the optional "include specials in chronological order" toggle if you want it.
  3. **TVmaze fallback + reconciliation**: the new background job, the per-provider badge styling, the reorganization prompt.

  Each PR is independently shippable. Splitting like this also lets PR #1 prove out the watched-set model with no UX change before any user-visible behavior shifts.

- [ ] **(Under consideration) Push household sources out to all profiles**: When household-sources mode is on, there's currently no in-app way to write the shared list back to each profile's per-profile list. Disabling household mode restores each profile's pre-household list (which may be stale) rather than seeding from the household snapshot — that's the intentional non-destructive behavior. An optional explicit action — a button in Settings near the household toggle, visible only when household mode is on — would copy the current household source list into every profile (new UUIDs, intra-set alias / provider links remapped), replacing each profile's existing per-profile list after a confirmation step. Skipped during the May 2026 household-toggle rework because "either way is fine" per the design discussion; revisit if a real use case surfaces — e.g. a user curates the household list for a while, then wants to keep that list as everyone's per-profile baseline before turning household mode off.

- [ ] **Backup migration via scratch database**: At present, every database in the wild is at the same schema version (v12), so importing a backup is always a same-version restore and nothing needs migrating. The first schema change that isn't backwards-compatible with verbatim restore (a column rename, a row fan-out, anything where the bytes-on-disk for v_N data wouldn't sit cleanly in a v_(N+1) schema) is the trigger point for this work.

  **The plan.** Pre-built infrastructure is already in place:

  - Backups carry `schemaVersion` and `exportedAt` fields ([server/routes/dataIO.ts](../server/routes/dataIO.ts)).
  - `buildBaseSchema(db)` in [database-migrations.ts](../database-migrations.ts) constructs the current baseline schema from an empty database. Today that baseline is v12; it'll move forward as old migrations get retired. It's the lineage anchor: any later schema version is reached by calling this function and then applying migrations forward to that version.
  - `applyMigrations(db, targetVersion?)` accepts an optional target so a caller can run a partial slice of the ladder — `applyMigrations(scratchDb, BASE)` is a no-op when the scratch DB is already at the base, and `applyMigrations(scratchDb, BASE + k)` runs the next k migrations.

  **Orchestration to write.** A new function, probably `restoreBackupViaScratch(backup)` in dataIO.ts:

  1. Open a scratch SQLite database (`new Database(':memory:')` or a temp file).
  2. Call `buildBaseSchema(scratchDb)`. The scratch DB is now at the current baseline.
  3. If `backup.schemaVersion > baseline` (future case): `applyMigrations(scratchDb, backup.schemaVersion)`. Now the scratch DB matches the backup's schema.
  4. Bulk-insert the backup's rows verbatim into the scratch DB — schemas match, no transforms needed.
  5. `applyMigrations(scratchDb)` to bring the scratch DB to LATEST. Each migration's data-transformation logic runs against real rows (the v_N → v_(N+1) transforms are exactly what the SQL ladder was designed for).
  6. Read every row out of the scratch DB and apply to the live DB via the existing replace / merge helpers.
  7. Close and delete the scratch DB.

  **Why this rather than a JS-side row transformer.** The SQL migrations become the single source of truth for data-shape evolution. No parallel codebase to keep in sync; every future migration automatically powers backup migration too.

  **Until this lands.** When the first backwards-incompatible migration ships, the importer should refuse to restore backups with `schemaVersion < <breaking version>` and surface a clear error rather than silently inserting mis-shaped rows. The hint comment near `LATEST_SCHEMA_VERSION` in [database-migrations.ts](../database-migrations.ts) is the reminder to add that check at the moment it's needed.

- [ ] **Surface "already sent to whom" in the share flow**: We already record who each show has been sent to — `sent_recommendations` (for friend shares) and the implicit equivalent via `received_recommendations` / `pending_recommendations` on the other side for household members. None of that information is surfaced anywhere in the UI today, so the user has to remember (or risks re-sending the same show to the same person).

  **Proposed flow inversion**: pick recipients first, *then* pick shows. Today the user picks shows then optionally picks recipients; flipping that order makes the recipient set available at the moment we're filtering the show list, so we can hide shows already sent to everyone in the chosen group.

  - For **household shares**, the recipient set is the other profiles in the account. The picker step is a real choice. After it's confirmed, the show-picker filters out anything already in `pending_recommendations` / `received_recommendations` for *every* selected recipient. If a show has been sent to *some but not all* of the selected recipients, its tile shows a small indicator (e.g., "sent to Alice, Bob") so the user knows they're filling in gaps rather than starting fresh.
  - For **friend (external) shares**, the recipient list is optional — a friend share is "copy this bundle, send it through any channel." When the user skips the recipient-select step, we have no filter target, so the show list is unfiltered (current behavior). When they do tag recipients, we filter the same way as the household case using `sent_recommendations`.

  **Optional flourish — count badge on tiles**: each show tile in the picker (or even in the library view?) could show "shared with N people" as a small badge. Not sure it's actually useful — it's the kind of thing that sounds nice in principle but might just be visual noise. Defer until the recipient-first flow lands; if the data feels relevant once it's actually surfaced in context, the badge is a one-line addition.

  **Open questions worth thinking through before implementing**:

  - Do we surface "already sent" at the *tile* level (each show carries its own indicator) or at the *summary* level (a single line above the show list — "12 shows already sent to all selected recipients; 47 candidates remaining")? The summary is cheaper and less cluttered; the per-tile indicator is more transparent. Could do both.
  - Acceptance vs. send: a friend may have *received* a share bundle but not yet imported it. From our side it's "sent." Is that the right granularity, or do we want to wait for an acceptance signal? For household recommendations we already have a `status` column on `pending_recommendations` (pending / accepted / declined); we could surface that. For friend shares we don't get an acknowledgement signal at all, so "sent" is the only granularity available.
  - Re-sharing intentionally: sometimes you *want* to re-recommend something to nudge a friend. A toggle to "show shares I've already sent" lets the user override the filter when needed.
