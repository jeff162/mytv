# Keeping the web page current

An edit made on another device does not appear in an open web page until the page is reloaded. The web
client loads its lists when it opens (and again after it sends edits queued while offline) and
otherwise never asks again, and the server pushes nothing, by design: there is no permanent connection
(see _Sync Design_ in [PROJECT_OVERVIEW.md](../PROJECT_OVERVIEW.md)). The common case is harmless, which is why this is
deferred rather than urgent: most edits are made and read on the same device.

Two things make it worth doing later:

- **Opening a show reads the stale copy.** The review dialog (`src/components/ArchiveModal.tsx`) fills
  its rating and text from the library already in memory (`LibraryContext`), so a review edited on the
  Flutter app is not shown when the review is opened on the web, which is when a reader expects it.
- **Saving from the stale copy overwrites the newer edit.** The server applies the newest edit of each
  field (`server/services/fieldEdits.ts`), and a web save is always the newest. The web dialogs send
  fields the user did not change: the review dialog sends the rating and the text together, and the
  progress dialog sends the status and service with the position. So changing the stars on a stale page
  also sends the old text, and the text edited on the other device is lost with no warning.

The three parts below are independent and can land separately. The third is the one that prevents lost
data.

## Conditional list loads

Each list load says which copy the page already has, and the server answers "unchanged" with an empty
reply when it is still current. That makes it cheap to check on every page change and when the tab
becomes visible again, instead of only at open. The show list carries each show's TMDB detail, which is
most of its size, so an unchanged answer saves real transfer over a remote connection.

- **The version is a fingerprint of the reply (an HTTP ETag).** The page keeps the last `ETag` per list
  and sends it as `If-None-Match`; a `304` means keep what is on screen. Express already computes a weak
  ETag for every JSON reply and answers `304` when the request's tag matches, so the server needs little
  or nothing. A fingerprint is derived from the data itself, so it cannot go stale.
- **Why not the sync log's sequence.** `getLatestSequence` looks like a ready-made profile version, but
  not every write records a sync operation: the TMDB refresh (`POST /api/shows/refresh`) and backup
  restore/import (`server/routes/dataIO.ts`) change shows without one. A page holding that sequence
  would keep stale episode dates after a refresh. A separate counter bumped by every write would work
  but is one more thing every write path has to keep true; the fingerprint has no such obligation. The
  cost of the fingerprint is that the server still reads and serializes the list on each check, which is
  cheap at household size.
- **Client changes.** `api.getShows` adds a timestamp to defeat caching; that goes, replaced by the
  explicit `If-None-Match`. The lists are shows, sources, recommendations and contacts (`LibraryContext`,
  `RecsContext`).
- **Check when:** on switching pages, and when the tab becomes visible (`visibilitychange`). A refresh
  must not replace an edit open in a dialog; the dialog keeps its own working copy.
- **Service worker.** The `/api/` GET route is network-first and caches only `200` replies
  (`src/sw.ts`), so a `304` leaves the offline copy alone. Confirm the offline copy kept by
  `saveOfflineCopy` is also left alone on a `304`.

## Fetch the show when its dialog opens

Opening a single show is rare enough to always fetch it, so the review dialog (and the other per-show
dialogs that edit fields) start from the server's copy rather than the list in memory. The server has
no single-show read today (only `GET /api/shows`), so this adds `GET /api/shows/:id`. Offline, the
dialog falls back to the in-memory copy, as it does now.

## Send only what changed

The web's show edits send only the fields the user changed in the dialog, as the Flutter app's do, so a
save cannot write a stale copy of a field the user did not touch over a newer edit made elsewhere. With
the server's per-field rule, a star change and a text edit made on different devices both keep. The one
remaining overlap is the same field edited in two places, and there the later edit wins: that is the
rule, and it holds for typed text too, because a version can only say an edit started from an old copy,
not which edit came later.

- **Where:** the review and archive dialog (`src/components/ArchiveModal.tsx`) and the progress dialog
  (`src/components/UpdateProgressModal.tsx`) build their update from every field they show. Each
  compares with the copy it opened from and sends the differences. A save with nothing changed sends
  nothing.
- **Derived fields still go.** The progress dialog works out the status (and the acknowledged episode)
  from the position, and the archive dialog sets the status when archiving; those are part of the
  change the user made, so they are sent with it.
