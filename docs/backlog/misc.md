# Smaller backlog items

Items too small for their own file, grouped by area. When one grows a plan, a design or open questions
worth writing down, move it to its own file and list it in [README.md](README.md).

## Sync and profiles

### Flutter Delete All My Data

Flutter's Danger Zone offers Clear Device Data only. The web's Delete All My Data (`DELETE /api/data`) can
now be ported the way Replace was: for a profile on a server, through the server, which raises the sync
generations so the profile's other devices are asked; for a profile only on the device, on the device.

### A full restore from another system takes that system's id

Importing a full backup from another MyTV install writes that install's `instanceId` into the target
(`importFullBackup`'s caller in `server/routes/dataIO.ts`), so two systems can hold one id. Decided
direction: a full Replace from another system gives the target a new id, because its data is now
another system's; a full Replace from the same system and a full Merge keep the target's id. It needs a
device-side counterpart, because today Flutter silently records a different id at its saved address
(`ServerConnectionService.rememberServerIdentity`), starts with fresh sync positions and generations,
and would mix its old data into the new system's profiles. When the id at the saved address changes,
a device with synced data for the old id should get the reset prompt for each such profile (reload, or
keep on the device as with a profile removed from the server); a device with none just switches. The
web's other-install warning then says the target becomes a new system. Held back until Flutter's Replace
was done, which it now is; Flutter points full backups at the web app, so it did not block that.

### Linking or merging two copies of the same person

A device-local profile and a server profile for the same person (a phone's "Jamie" and the server's
"Jamie") stay separate today; `architecture.md` leaves linking/merging as future work on ids. A merge has
to keep one of the two share secrets, and friends invited with the other one need a new invite, so the
merge UI should make that choice visible rather than pick silently.

### Deleting a profile on the server leaves pieces behind

`DELETE /api/profiles/:id` removes the profile's shows, recommendations and contacts, but records nothing
for sync, and leaves its sources, sync log entries and device records (`sync_devices`). A device that has
the profile finds out only when its next sync is refused; Flutter then keeps the profile on the device
with its data (`SyncOrchestrator._keepOnDeviceOnly`). Decide whether the delete should also clear those
tables, and whether devices should learn of it directly rather than through a refused sync.

### Flutter cannot send the device join password

A server with `MYTV_DEVICE_JOIN_PASSWORD` set refuses device-origin profile creation and new sync devices
without the password (`server/deviceJoinAuth.ts`), and Flutter has no way to enter or send it. So
creating a server profile from Flutter, adding a device profile to the server, or syncing a new device all
fail on such a server.

### Flutter sync transport policy controls

Flutter runs opportunistic debounced sync after local mutations, on tab switches while offline and on app
resume, with a fixed retry gap after offline failures and manual sync bypass. The remaining
transport-policy layer is product/platform work: decide whether to expose a "Sync over cellular" setting,
add network-change hooks where the platform allows them without heavy permissions, and surface clearer
user feedback while the server cannot be reached.

### Device/profile/server settings ownership cleanup

The intended long-term model is that profiles are stable identities, not "local" or "server" types. A
profile can exist on one device, multiple devices, the server, or all of those places; device/server
labels describe where copies currently live. Device-owned settings should stay local to the installed app
copy, while server/account settings should describe shared household behavior. Current examples:
Flutter's **Search for Matches When Adding Shows** is a device-local preference, **Household Sources** is
a device-local opt-in gated by the connected server's household-source capability, and **Local
Configuration** owns device name/server connection/TMDB/debug controls. Future server settings should add
a **Manage Devices** utility so the household server can show connected devices, last-seen/sync
information, and which profiles each device has joined.

### Move .env runtime controls into app-managed config surfaces

As native clients become primary, environment-only toggles are no longer sufficient for day-to-day setup.
We need a migration path where server and client runtime settings are represented as versioned app config
models (with sane defaults), editable in-app, and persisted in app-owned storage. `.env` should remain
available as an operator override/bootstrap mechanism, but not the only configuration surface.

Initial split to implement:

1. **Server-owned config** (host-level): port/mDNS/authorization mode/logging and other process knobs
   remain server-scoped, with API exposure for read/update where safe.
2. **Client-owned config** (device-level): server base URL/discovery preference/profile bootstrap/feature
   flags live in the native app database/preferences.
3. **Compatibility layer**: startup reads `.env` + stored config and applies deterministic precedence so
   upgrades are predictable.

## Sources

### Optional source duplicate review UI

Native household-source opt-in currently treats same-name household rows as canonical. That keeps the
first sync deterministic and prevents duplicate provider rows from spreading through the household list.
If this feels too blunt in real use, add a later review/merge UI that lets the user compare
local-vs-household source details before adopting the household row. This is a product recovery/clarity
enhancement, not a blocker for the current sync correctness slice.

### (Under consideration) Push household sources out to all profiles

When household-sources mode is on, there's currently no in-app way to write the shared list back to each
profile's per-profile list. Disabling household mode restores each profile's pre-household list (which may
be stale) rather than seeding from the household snapshot — that's the intentional non-destructive
behavior. An optional explicit action — a button in Settings near the household toggle, visible only when
household mode is on — would copy the current household source list into every profile (new UUIDs,
intra-set alias / provider links remapped), replacing each profile's existing per-profile list after a
confirmation step. Skipped during the May 2026 household-toggle rework because "either way is fine" per
the design discussion; revisit if a real use case surfaces — e.g. a user curates the household list for a
while, then wants to keep that list as everyone's per-profile baseline before turning household mode off.

## Flutter parity and polish

### Flutter parity audit

The Flutter port of each page should be tracked against the explicit matrix in
`docs/flutter-parity.md`. The server/web version remains the reference for show-management
behavior and interaction shape; Flutter differences are acceptable only when they are documented as
intentional platform/local-first differences. Watch Now, Library and Recs have had their visual passes,
and so have Settings (apart from Manage Data) and Sources. The immediate next target is sync investigation
for profile placement drift; the parity doc's remaining `partial` rows list what else is open.

### Flutter visual leftovers from the Watch Now pass

(1) Bottom navigation labels are title case; the web shows them uppercase (HOME, LIBRARY, RECS,
SETTINGS). (2) The web supports dark mode; Flutter has only the light theme. `buildMyTvTheme` and
`MyTvColors` are the place to add a dark variant, and the hard-coded colors in ported widgets would need to
move to theme lookups first.

### Flutter server banner can say "online" after the server stops

The banner's online/offline comes from the last session load (`session.instanceId`, read when the home
snapshot reloads at startup and after most actions), not from a live check, and a failed sync does not
update it. After the server stops it keeps saying "online" until something reloads the snapshot. Decide
whether a failed sync or request should mark the session offline, or the banner should check on its own.
Profile creation no longer depends on it: an unreachable server falls back to a device-only profile.

## Shows and library

### Keep the picked show when adding a recommendation

In both clients, picking a show suggestion in the Add Recommendation form fills in the title and nothing
else, so a recommendation added by hand has no TMDB id or poster. Its card has no poster or details line,
and Accept cannot fetch TMDB details for the new show. Shared recommendations carry both. Keeping the
picked show's TMDB id and poster (and perhaps its suggested service) on save would fix this; it is a small
change in each client, deferred to keep the Recs pass a straight port of the web.

### Update Progress asks TMDB each time it opens

The web's Update Progress dialog fetches the show's season list from TMDB (`GET /api/tmdb/show/:id`) every time it opens, though the show's stored `tmdbData` probably already holds it. Reading the stored seasons would follow the rule in [architecture.md](../architecture.md#tmdb-data-is-stored-not-looked-up) and let the dialog work offline. Check what Flutter's equivalent does at the same time. The episode list per season is a separate fetch and may need storing too.

### Restoring a backup twice duplicates shows without a TMDB id

Merge & Update matches shows by TMDB id, in both the server's import and Flutter's device restore, so a show
entered by hand never matches and is added again each time the same backup is merged. Matching such shows by
id (a backup restored into the profile it came from keeps them) or by title would fix it; change both clients
and `test/fixtures/backup-merge.json` together.

### No duplicate check for manually entered shows

Add Show marks and blocks search results already in the library (by TMDB id) in both clients, but a show
entered by hand, skipping search, is never checked against existing titles. Decide whether to warn on a
title match, since manual titles may legitimately repeat.

### Library archive edge cases

Two small gaps in both clients, left as-is for now. (1) Ties in last-watched time within "Finished Early"
have no defined order: the web falls back to server `updatedAt DESC` order, Flutter to title order (and
Dart's sort is not stable for longer lists). A title tie-break in both helpers would settle it. (2) An
archived show whose status is neither `archived` nor `completed` (for example after sync drift) is counted
in the Archive tab but appears in neither group, so it is invisible. Decide whether it should show under
one of the groups.

## Server, web client and tooling

### Remove the browser-storage timestamp converter at 1.0

(ADR-014) `src/lib/storageUpgrade.ts` exists only to read text timestamps that browser storage wrote
before schema 20. Drop it once pre-1.0 browsers are no longer supported. `convertLegacyTimestampFields`
stays, because migration 20 uses it.

### Server test coverage gaps

Server tests live under `server/tests/` using Node's built-in runner (`npm test`, also run in CI); the
Flutter client has its own suite under `clients/flutter/test/`. Still untested from the May 2026
code-review list:

- `database-migrations.ts` — especially the v5 split-account/profile path and the v6
  `contacts.profileId` rename, since those touch existing rows. Only migration 20 has an upgrade test
  (`server/tests/timestampMigration.test.ts`, from a schema-19 database); older upgrade paths are not
  exercised.
- `src/lib/utils.ts` — `parseTmdbData` normalization against fixture TMDB blobs.
- `server/updateClause.ts` — `buildUpdateClause` allow-list filtering, including the dropped-keys
  console.warn path.

### Format the TypeScript side with Prettier, and keep it formatted

Most tracked TypeScript, JavaScript and JSON (85 files in November 2026) is off the repo's `.prettierrc`,
because nothing enforces it: CI checks only `dart format`. `npm run format` (`prettier --write .`) has no
`.prettierignore`, so it would also rewrite Flutter build output and the Markdown docs. The plan: add a
`.prettierignore` (`clients/`, build and release output, `*.md`), format the tracked source in one
formatting-only commit, list that commit in `.git-blame-ignore-revs`, and add a `prettier --check` step to
CI. Held back until the Replace / sync-generations project was done, which it now is, because the
reformat touches nearly every server and web file that project changed.

### Remaining `npm audit` findings (build tooling only)

After the October 2026 dependency refresh, `npm audit` reports only moderate and low findings, all in
tools that run at build time: electron-builder's dependency tree (`@electron/asar`, `glob`, `minimatch`,
`ejs`, `rimraf`, `temp` and others) and `workbox-build` through `vite-plugin-pwa`
(`@rollup/plugin-node-resolve`, `deepmerge`). None of them ships in the app or runs on the server.
`npm audit fix --force` "fixes" them by downgrading to very old electron-builder and vite-plugin-pwa
releases, which would break packaging, so don't run it. Recheck when electron-builder or vite-plugin-pwa
release updates, and upgrade normally then.

### AuthContext profiles fallback narrower than before

Pre-code-review, `AuthContext.fetchProfiles` fell back to a private `mytv_profiles_cache` localStorage
entry on **any** failure (timeout, 5xx, parse error). Post-migration, `api.getProfiles()` only falls back
via the shared `mytv_fallback_/api/profiles` cache, which kicks in only when `navigator.onLine === false`
or the server returns a 504. On other server errors the call now throws and AuthContext sets
`profiles = []`. Rare in practice — the household-LAN deployment basically never hits "server reachable
but failing" — but worth knowing if it surfaces. Cleanest fix would be a `cacheOnError: true` option on
`fetchWithAuth` so the broader fallback can be opted into per-call. Surfaced during item #5 of the May
2026 review; deferred as low-priority.
