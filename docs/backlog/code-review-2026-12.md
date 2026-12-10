# Code review findings, December 2026

Six reviews of the whole codebase ran before the repository goes public. Each looked at one question:

1. Does the code do what `architecture.md` and `decisions.md` say?
2. Where one place solved a problem carefully, do its siblings?
3. Does the code follow the documented guidelines?
4. Do the web app and the Flutter app agree?
5. Does every sync scenario hold on every client, including interruptions?
6. Security, against the trust model, before going public.

This file is the work that came out of them, grouped by how much it matters and roughly in the order
to do it. Duplicate findings are merged. Each item names the code by file and function rather than by
line, so it stays findable as the code moves. The full reports, with line references, inputs that
reproduce each finding and the checks that would settle the uncertain ones, are kept outside the
repository in `notes/reviews/2026-12/`; the prompts that produced them are kept with the user's notes.

Remove an item when it is done, and the file when it is empty. An item marked _unconfirmed_ needs the
check its report gives before it is worth fixing.

## 1. Security: before the repository goes public

The trust model is that anything on the household network is trusted (SECURITY.md). These are the
ways around that boundary, or into the server, that a reader of the public source would find.

- **Requests under any host name are answered (DNS rebinding).** The server accepts any `Host` header,
  so a web page someone in the household opens can point its own name at the server and use the whole
  API from their browser: export everything, read the TMDB key when it is provided to clients, wipe the
  data. Refuse requests whose `Host` is not one of the server's own names, its addresses or the Caddy
  names, on the API and the static files alike.
- **The protocol check is case-sensitive, Express routing is not.** `refuseOtherProtocol` in
  `server/protocol.ts` tests `req.path.startsWith("/api/")`, so `/API/...` skips it, and the instance
  check with it. That also removes the cross-site barrier the required header gives today (a custom
  header forces a preflight the server never answers). Compare case-insensitively, or turn on
  case-sensitive routing.
- **The share-code regex is slow on long whitespace.** The armored-block pattern in
  `server/services/share.ts`, `src/lib/bundleUtils.ts` and Flutter's `share_bundle.dart` backtracks
  quadratically on a run of spaces with no end marker, so one pasted message freezes the server, the
  web tab or the app. Find the markers with `indexOf`, or allow whitespace only between payload
  characters, and cap the payload length.
- **Poster addresses from share codes are not checked.** `readIncomingShows` in
  `server/services/shareImport.ts` stores `posterUrl` as sent, and both clients load it, so the sender
  chooses an address every household device fetches, including addresses on the household network.
  Accept only TMDB image addresses or the server's own image-proxy form (`proxiedImageUrl` already
  has the rule), on import in both clients and when rendering. The AI fallback in
  `server/routes/search.ts` returns an unchecked `posterUrl` the same way.
- **The TMDB key can reach the logs.** TMDB URLs carry `api_key=`, and `fetchJson` in
  `server/services/tmdb.ts` logs the whole URL when a request fails. Send the key in a header or
  redact it before logging.
- **The image cache is swept only at startup.** `runCacheSweep` runs once after start, although
  `imageCache.ts` calls it periodic, so distinct TMDB images requested from the network accumulate until
  the next restart. Sweep on a timer and cap the cache's size.
- **Smaller hardening.**
  - TMDB show and season ids in `server/routes/tmdb.ts` go into the TMDB path unchecked; validate them
    as integers as `/api/search/:mediaType/:tmdbId` does.
  - The Electron control window (`nodeIntegration` on, already noted in `code-review-electron.md`) has
    no `will-navigate` or `setWindowOpenHandler` guard, so a file dragged onto it navigates the window
    with Node available; and `userDataPath` goes into `innerHTML` unescaped.
  - The 50 MB JSON limit in `server/api.ts` applies to every route; only backup import needs it.
  - Flutter's "Details on TMDB" link launches any stored `tmdbLink` with a scheme; limit it to https.
  - `x-account-id` is still honoured by profile create and list (`server/routes/profiles.ts`),
    although `server/auth.ts` says it is ignored, so a profile can be made that no screen lists and the
    API cannot delete. The `__household__` scope id is not reserved as a profile id either.

## 2. The web app's offline queue

The web queue gives much weaker guarantees than Flutter's, and no scenario in `sync-scenarios.md` covers
it. These are all in `processSyncQueue` (`src/lib/api.ts`) and the queue in `src/lib/syncOperations.ts`,
so they are best fixed together.

- **The queue is cleared before replay starts.** Closing or reloading the tab mid-replay loses every
  change not yet sent, and two tabs can both read the queue and send everything twice. Remove each
  item only once the server has accepted it.
- **Every answer counts as sent.** Only a protocol refusal is handled. A 5xx (including the gateway
  errors `fetchWithAuth` treats as unreachable), a 400, or a stale-progress refusal drops the change with
  no message, where the live path tells the user and refetches. Treat 5xx as still offline and report
  refusals.
- **Replayed edits are stamped when they arrive.** The server's PATCH records field edit times as
  arrival time and the queued request carries no edit time, so an edit made offline hours ago beats
  every edit made elsewhere since, against "newest edit wins field by field". The sync envelope
  `architecture.md` describes is built but never sent. Send the edit time with queued requests.
- **Restores don't reach the queue.** The web app has no notion of generations, so after a profile
  Replace or Delete All on the server, queued POSTs recreate rows in the wiped profile and PATCHes land
  on the restored rows. Either check generations or record this as an accepted gap (ADR-016 speaks of
  devices).
- **Replay can run out of order.** When a timed-out request is queued and a later request succeeds,
  reachability returns without a replay, so new edits go straight to the server and the older queued
  one lands afterwards. A request that timed out but was applied is applied again later.
- **A protocol bump with changes queued stalls the web app.** Each ping clears the refusal and replays,
  the old request is refused again, and every new write queues behind it. Latent until the first bump;
  the conversion step in `QUEUED_REQUEST_UPGRADES` is what prevents it.

## 3. Server write paths

- **`DELETE /api/sources/:id` deletes in any scope.** When the id is not in the caller's scope it
  falls back to deleting by id alone, after clearing links to it in every scope, and records no sync
  operation. It can delete another profile's source, or the per-profile rows the household toggle
  promises to keep, and devices never hear of it. Remove or scope the fallback.
- **Merge moves position without bumping `progressVersion`.** Both Merge paths in
  `server/routes/dataIO.ts` set the position but leave the version, so a progress edit queued offline
  before the merge passes the stale check and winds the restored position back (ADR-006).
- **`PATCH /api/sources/:id` ignores base versions.** It bumps and writes every group it is sent, and
  the web edit dialog sends them all, so a web edit from an older page undoes an alias, provider or
  suspend change made on another device. Sync push already refuses the same change (ADR-022).
- **A show's `status` is not validated anywhere.** POST, PATCH, sync and backup accept any string, and
  POST without one stores NULL (the named column overrides the default). A show with no known status is
  on neither Watch Now nor Library. One shared validator, as rating has, covers every entry point.
  POST should also state every column (the defaults footgun in `agent-profile.md`).
- **Some sync refusals come back as "stored only".** `isRejectedSyncOperation` in
  `server/routes/sync.ts` misses reasons such as invalid media types, `missing …` and
  `profile mismatch`, so those operations stay in the log, are pulled by other devices, and the pushing
  device sees no error.
- **Name matching folds only ASCII on the server.** SQLite's `LOWER()` leaves "É" alone while both
  clients fold it, so share-import duplicates, backup Merge of friends and sources (a name cannot even
  match itself), and source-name uniqueness differ between the server and a device. Compare in
  JavaScript, or store a folded key.
- **The household toggle rewrites the shared list without a generation** _(unconfirmed)_. Turning
  household sources off and on deletes and re-creates the household rows with new ids, and devices
  opted in keep the old ones (ADR-016).
- **Smaller.**
  - Source names are unique per scope only where the routes check; Replace, full import and the toggle
    copy don't, and a PATCH with `name: ""` skips the check.
  - "A progress edit takes Want to Watch to watching" runs in sync but not in the show PATCH, although
    `showProgress.ts` says both share it; it holds only because the web always sends `status`.
  - "No profile is its own friend" is enforced only by the migration that cleaned it up.
  - `POST /api/sources` stores `type` raw while sync normalizes it.
  - Accept builds the show's sync payload by hand, a third copy that already differs from the shared
    serializers; and the merge-import show insert has no fallback for a missing `createdAt`.
  - Five hand-written `INSERT INTO shows` with different column lists (sources and recommendations
    likewise); a new column needs adding in each.
  - A server database newer than the code is not refused; `applyMigrations` skips it.

## 4. Flutter

- **Add Title with I'm Caught Up on a show whose only aired episodes are specials.**
  `add_show_dialog.dart` clamps season 0 to 1 and keeps the episode, storing S1 E_N_, so when season 1
  airs its first _N_ episodes are already watched. The web stores the specials as watched instead.
  Update Progress has the guard (`latest.season > 0`); Add Title needs it, and a fixture case for the
  position Add Title writes.
- **A change and its queue entry are not written together.** `storeLocalEdit` makes a show edit atomic,
  but show create and delete, sources, contacts, recommendations (Accept is four steps), recommender
  rows, sent records, share import and `queueProfileForUpload` write the row and then queue it. Killed
  in between, a create never syncs and a delete comes back.
- **Only 200 changes are sent before a profile is removed or replaced from the device.**
  `sendBeforeRemoving` and `_resetProfileOnServer` run one sync, and a push sends one batch of
  `batchSize`; the rest are discarded. Push until the queue is empty.
- **Edits that start from the caller's copy.** `ContactMutationService.updateContact` writes the copy
  the friend sheet loaded, so a link pulled while the sheet was open is undone locally;
  `ShowMutationService._storedShow` is the pattern. When the show was deleted meanwhile, `_storedShow`
  falls back to the caller's copy and brings the row back.
- **Archiving doesn't set `lastWatchedAt`.** The web, the server's PATCH and sync all do, so Finished
  Early orders differently on the device (permanently for a private profile).
- **Re-adding a profile can skip other devices' changes.** When `POST /api/sync/profiles` meets an id it
  has, it moves the cursor to the latest sequence without a pull, and the additive seed never delivers
  deletes from that window.
- **The reconcile pull after a skipped push starts from the acknowledged cursor**, re-reading the whole
  retained log for a device that was away long. Correct, but slow.

## 5. Guards and tests

- **The full-backup round trip covers one show.** `backupImport.test.ts` seeds one profile and one show;
  the restore touches every table in the export list. Grow the fixture to every table and awkward
  shape.
- **Nothing fails when a table is left out of the full backup.** The export and wipe lists in
  `dataIO.ts` are kept by hand. Derive the table list from `sqlite_master` as `profileDeletion.test.ts`
  does.
- **Nothing guards `UPDATABLE_COLUMNS`.** A synced column missing from the allow-list is dropped
  silently from every PATCH and sync update. Check schema columns minus the allow-list against an
  explicit list of server-managed columns.
- **Shared fixtures don't cover** share-import classification, non-ASCII names in Merge, the position
  Add Title writes, or the fields the cross-client test leaves out (`lastWatchedAt`,
  `lastAcknowledgedEpisode`, `watchingSpecials`, service, marks).

## 6. Web UI consistency

- **The tap-twice confirm is copied seven times.** Delete All My Data and the destructive restore never
  disarm, the recommendation details delete has no timeout, and the show list's shared `deletingId`
  lets one card's timer disarm another. Build one component that mirrors Flutter's
  `TapTwiceDeleteButton`.
- **About twenty dialogs are built by hand.** Several lack the `max-h-[85vh]` rule in `ui-patterns.md`
  (ArchiveModal, LinkToFriendDialog, the DataManager dialogs, Edit Source), so their buttons can fall
  off a short phone screen; the DataManager dialogs use animation classes no plugin provides; and
  `ModalHeader` has no callers.
- **Accepting a recommendation offline reports failure.** The POST is queued and returns no show id, so
  `RecList` says "Failed to accept recommendation" though the show is created on replay. Undoing an
  Accept deletes through the API directly and leaves the show on screen.
- **The source mutators start from the rendered list.** `addSource`, `updateSource` and `deleteSource`
  in `LibraryContext` roll back over each other when two overlap, and source saves are not serialized
  the way show saves are.
- **Smaller.** Recs order after a server restore differs on devices (restored rows share an
  `updatedAt`); the offline "needs the server" sentence differs between clients and could come from
  `shared/messages.json`.

## 7. Comments

- **Missing system comments** at three entry points a reader has to reverse-engineer:
  `applySyncOperation` in `server/services/syncApplier.ts` (the conflict model), `LocalSyncService`
  (cursor, generations, held changes) and the web offline queue in `syncOperations.ts`.
- **A false comment.** `LibraryContext.tsx` says only that file subscribes to the refresh event and that
  `processSyncQueue` fires it; RecsContext subscribes too, and the queue fires `offline-sync-complete`.
- **Change-log phrasing** to rewrite in the present tense: the "Background: before this context
  existed" paragraphs in LibraryContext and RecsContext, `updateClause.ts`, `services/tmdb.ts`, the
  error comment in `api.ts`, and the `dataIO.ts` note about a schema version from before the baseline.
- **Dead code kept by comments:** the `onSuccess` props of ArchiveModal and UpdateProgressModal, and an
  unread `deletingId` in RecList.
- `parseTmdbData` in `utils.ts` converts old cached rows with no expiry.

## 8. Stale docs

- `flutter-parity.md` (Rec Cards, Accept) and `RecommendationMutationService`'s comment say Accept makes
  a watching show; it makes a Want to Watch one.
- `architecture.md`:
  - device registration happens on pull and push, not only at acknowledgement;
  - the schema numbers cited from before the baseline ("server schema 23", "before server schema 20")
    no longer mean anything; cite the constant;
  - the web request timeout is not 2 seconds; cite the constant;
  - the "idempotent sync-operation envelope" is never sent (see section 2);
  - the scaffold-stage wording about queue entries and DTO stubs, and the service-worker mention.
- `sync-scenarios.md` has two scenarios numbered 8b, and 8a comes between them.
- `ui-patterns.md` "Show card actions" says the pencil opens the Notes dialog twice.
