# Code review findings, December 2026

Six review criteria:

1. Does the code do what `architecture.md` and `decisions.md` say?
2. Where one place solved a problem carefully, do its siblings?
3. Does the code follow the documented guidelines?
4. Do the web app and the Flutter app agree?
5. Does every sync scenario hold on every client, including interruptions?
6. Security, against the trust model

This file is the work that came out of them, grouped by how much it matters and roughly in the order
to do it. Duplicate findings are merged. Each item names the code by file and function rather than by
line, so it stays findable as the code moves. The full reports, with line references, inputs that
reproduce each finding and the checks that would settle the uncertain ones, are kept outside the
repository in `notes/reviews/2026-12/`; the prompts that produced them are kept with the user's notes.

Remove an item when it is done, and the file when it is empty. An item marked _unconfirmed_ needs the
check its report gives before it is worth fixing.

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
