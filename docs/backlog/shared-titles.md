# Shared Titles

Keep what MyTV knows about a show or movie once, in a `titles` table, and let each profile's row hold only
what is that profile's own. To be built before the refresh work in [tmdb-usage.md](tmdb-usage.md), which is
much simpler on top of it.

## Why

The server keeps each title once (ADR-027, and
[TMDB data is stored, not looked up](../architecture.md#tmdb-data-is-stored-not-looked-up)). In Flutter,
`shows` and `recommendations` each still carry a full copy of the details, per profile, and sync still sends
them inside each show. So:

- A title in several profiles is stored once for each on a device, and fetched from TMDB once for each, by
  the server too.
- Every sync sends the details of every show (`GET /api/sync/snapshot`), changed or not. They are nearly
  all of what a sync transfers.
- The server's details replace a device's on every sync, even when older
  (`LocalSyncService.seedFromServerSnapshot`), so a device that refreshed from TMDB loses the result at its
  next sync.

## The split

| `titles`: one row per show or movie | `shows`: one row per profile and title |
| --- | --- |
| `mediaType` and `tmdbId`, together the key | Which title it is (`mediaType`, `tmdbId`) |
| TMDB's name, poster, last and next air dates, season and episode totals | `title`, used when there is no `titles` row |
| The stored details (`tmdbData`): seasons, episodes, networks, where it streams | `service`, the source the user chose to watch it on |
| The watch region the details are for | Position, `status`, archived, `lastAcknowledgedEpisode`, `watchingSpecials` |
| `fetchedAt`: when TMDB last answered, in epoch milliseconds (ADR-014) | `rating`, `comments`, `suggestToOthers`, `lastWatchedAt` |
| Later: data from other providers, each with a fetch time of its own | `availableSince`, worked out from this profile's sources |

Episode marks and recommenders stay in their own tables, linked to the profile's row. The server and every
device each have a `titles` table.

## Decisions

- **Recommendations stay in their own table** and use the same `titles` rows. A recommendation is not on
  the user's list until it is accepted, so merging the two tables would be a separate redesign.
- **A show entered by hand has no `titles` row.** It has no TMDB id, and two people's "The Office" may be
  different shows, so there is nothing to share it by. This is why `shows` and `recommendations` keep a
  `title`.
- **Seasons and episodes stay inside the stored details**, not in a table of their own, because nothing
  queries across episodes.
- **`fetchedAt` is separate from `updatedAt`.** `updatedAt` decides whose edit wins, so a refresh that moved
  it would look like an edit. `fetchedAt` is set only when TMDB answered.
- **The newest fetch wins, but stored episode dates are kept.** Dates are fetched for the seasons around one
  viewer's position, and other profiles may be on other seasons. An update therefore keeps the stored
  episodes of any season it does not carry.
- **Titles are not user edits.** They sync apart from the operation log: no operation, field edit time,
  collision or `updatedAt` change.
- **Titles only in a Local to device profile are never sent to the server**, because they would reveal what
  that profile watches. That profile still uses, and refreshes, the device's shared rows.
- **A title no show or recommendation uses is removed**, on the server and on each device.

## Keeping the change contained

- **Reads keep today's shape.** The server's readers (`profileSnapshot.ts`) and Flutter's `LocalDatabase`
  join the two tables and return a show as it looks now, so the screens and show rules barely change.
- **Backups keep their format.** Export joins and import splits, so a backup stays complete on its own and
  existing ones still restore. Both clients write and read them (`dataIO.ts`, `backup_export.dart`,
  `backup_import.dart`).

## Stages

1. **Server.** Built: `server/titles.ts`, `server/services/fetchedTitles.ts` and migration 50. API and sync
   shapes stayed the same, so there was no protocol bump.
2. **Flutter.** The same in the device's database, splitting each pulled row as it is stored.
3. **Sync titles on their own, and refresh by age.** The snapshot stops carrying details inside shows; a
   device gets the titles newer than its own and sends the ones it holds newer. This changes payloads, so it
   bumps the [API protocol](../architecture.md#api-protocol) and the server and apps update together. The
   refresh rules are in [tmdb-usage.md](tmdb-usage.md#refresh-by-age).

## To get right

- **Filling the table.** Copies of one title differ, and none records when it was fetched. Merge their
  episode dates by the rule above and leave `fetchedAt` empty, so the title counts as out of date.
- **Details arriving inside shows (stages 1 and 2).** Until stage 3, devices still send `tmdbData` in show
  creates and edits, with no fetch time. Take it when the title has no details yet, and otherwise keep the
  stored copy, since nothing says which is newer. The server also takes the episodes of a season the stored
  copy has none for, because a show added from a recommendation's title would otherwise wait for a refresh
  to know what has aired.
- **Queued changes at the bump (stage 3).** Edits queued on a device or in the web's offline queue may hold
  the moved fields, so each side needs its conversion step.
- **`availableSince` is per profile.** New details for a movie have to recompute it for every profile that
  has it, from that profile's sources (`availableSinceAfterRefresh`), whether they came from TMDB or a sync.
- **Posters without a title row.** Both clients set a poster only from a picked TMDB title, so a row without
  a TMDB id has none to keep, and the server dropped the column.
- **Watch region.** Where a title streams depends on the region, and the server's (`TMDB_WATCH_REGION`) and a
  device's (`tmdb.watchRegion`) are set separately. Exchange titles only when they match; otherwise each
  keeps its own. Changing the region makes every stored title out of date.
- **What a device sends is checked.** An upload changes a title for the whole household, so validate the id
  and shape, and treat a `fetchedAt` in the future as now, so a device with a wrong clock cannot block later
  updates.
- **The moved columns leave the edit lists**: Flutter's `syncedShowFields`, as they did the server's.

When each stage is built, update _TMDB data is stored, not looked up_ in
[architecture.md](../architecture.md#tmdb-data-is-stored-not-looked-up).
