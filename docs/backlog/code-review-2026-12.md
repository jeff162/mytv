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

## 3. Server write paths

- **A full-backup Merge never matches a hand-entered show** _(unconfirmed)_. `importFullBackup` in
  `dataIO.ts` looks a show up by `tmdbId = ?` only, so a show with no TMDB id never finds the one already
  here, where the per-profile Merge matches it by title (`matchHandEnteredShows`). The backup's row then
  goes to `insertShowRaw`, an `INSERT OR REPLACE` by id: a show with the same id is overwritten whatever
  its `updatedAt`, which can wind back newer edits, and one with another id is added a second time.
- **Smaller.**
  - Source names are unique per scope only where the routes check; Replace, full import and the toggle
    copy don't.
  - "No profile is its own friend" is enforced only by the migration that cleaned it up.
  - `POST /api/sources` stores `type` raw while sync normalizes it.
  - Accept builds the show's sync payload by hand, a third copy that already differs from the shared
    serializers; and the merge-import show insert has no fallback for a missing `createdAt`.
  - Five hand-written `INSERT INTO shows` with different column lists (sources and recommendations
    likewise); a new column needs adding in each.
  - A server database newer than the code is not refused; `applyMigrations` skips it.
  - Backup restore (both the full and the per-profile path in `dataIO.ts`) takes each profile's
    `accountId` from the file and does not refuse the `__household__` scope id, so an edited backup
    can make a profile no screen lists. The API paths use the `local` account and refuse that id.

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

- **Missing system comments** at two entry points a reader has to reverse-engineer:
  `applySyncOperation` in `server/services/syncApplier.ts` (the conflict model) and `LocalSyncService`
  (cursor, generations, held changes).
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
  - the scaffold-stage wording about Flutter's DTO stubs.
- `sync-scenarios.md` has two scenarios numbered 8b, and 8a comes between them.
- `ui-patterns.md` "Show card actions" says the pencil opens the Notes dialog twice.
