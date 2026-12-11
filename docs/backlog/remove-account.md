# Remove the Account

The account is left over from the login mode ADR-013 removed. Every request now belongs to the single
`local` account, so "account" just means "this server", but the schema, the wire format, backups and
both clients still carry it. Removing it closes a known bug, takes out code that passes a constant
around, and stops readers having to work out that an "account setting" is a server setting.

Not scheduled. It is mostly mechanical, but it touches most server files, so it is a change of its own,
not something to fold into another one.

## Why

- **A known bug goes away.** Backup restore (both paths in `server/routes/dataIO.ts`) takes each
  profile's `accountId` from the file, so an edited backup can make a profile no screen lists
  ([code review, section 3](code-review-2026-12.md#3-server-write-paths)). With no column there is
  nothing to take.
- **The word misleads.** The web app's Household Sources note says "every profile in this account",
  and `accountSettings.ts`, `sourceScope.ts` and the docs talk about account-scoped data, when all of
  it is server-wide.
- **Dead code.** About 400 references in 29 server and web files, and about 70 in the Flutter app,
  pass or check a value that is always `'local'`.

## What carries it today

- **Server schema** (`database-migrations.ts`, schema version 47):
  - `accountId` on `profiles`, `private_profiles`, `account_settings`, `sync_operations`,
    `sync_devices`, `sync_tombstones`, `sync_generations` and `sync_log_floors`. It is part of the
    primary key of `account_settings`, `sync_devices`, `sync_tombstones`, `sync_generations` and
    `sync_log_floors`.
  - `userId` holding the same value on `shows`, `sources`, `recommendations`, `contacts`,
    `recommenders`, `episode_marks`, `received_recommendations` and `sent_recommendations`.
  - Indexes led by `userId` (`idx_shows_user_*`, `idx_recommendations_user`,
    `idx_received_recommendations_user`, `idx_sources_user`) and by `accountId` (the `sync_*`
    indexes). The `userId` ones do no filtering, since every row has the same value.
- **Server code:** `req.accountId` from `server/auth.ts`, passed into `sourceScope.ts`,
  `syncGenerations.ts`, the sync log, tombstones, devices, profile creation, private profiles,
  household shares, and every route that writes rows. `server/db/types.ts` declares the columns.
- **Wire:** both clients send `x-account-id`, which the server ignores. The sync device record
  returned to Flutter carries `accountId`, and Flutter's `SyncDevice.fromJson` requires it.
- **Backups:** the profile export (`mytv-backup-all`) writes top-level `userId` (the profile id) and
  `accountId`, and each row carries `userId`. Flutter's export (`backup_export.dart`) writes the
  same shape. The full backup carries the columns as they are in each table.
- **Web app:** `src/lib/api.ts` sends the header, `src/lib/types.ts` has `accountId` on profiles and
  optional `userId` on shows, sources, recommendations and contacts, and `src/lib/episodeMarks.ts`
  copies `userId`.
- **Flutter app:** `lib/src/auth/` (`AuthService`, `AuthState` with a bearer token and `auth.accountId`
  setting) is the rest of the old login mode. Session bootstrap resolves and passes the account id,
  the sync client sends it, and the local configuration page shows an "Account" row. Flutter's local
  database has no account columns.

## Plan

1. **Schema migration (48).** Drop every `accountId` and `userId` column and the indexes led by them,
   and add `profileId` indexes where a dropped index was the only one serving a query. Tables whose
   primary key includes `accountId` are rebuilt (create, copy, drop, rename); SQLite's
   `DROP COLUMN` handles the rest once their indexes are gone. Update `buildBaseSchema` to match, so
   a fresh install and a migrated database come out the same, which the migration tests already
   check.
2. **Rename `account_settings`.** To `settings` (one row per key), in the same migration. The API
   path `/api/account-settings` and the `settings` block in backups are renamed or kept as decided
   below.
3. **Server code.** Remove `req.accountId` and every parameter it feeds. `getSourceScopeId`,
   `isHouseholdMode`, `raiseSyncGeneration` and the settings helpers lose their account argument.
   Remove the comment in `server/auth.ts` about the ignored header.
4. **Backups.** Imports ignore `accountId` and `userId` wherever they appear, so every existing
   backup still restores. Exports stop writing them. This fixes the backup bug above; remove that item
   from the code review backlog.
5. **Wire.** Raise `API_PROTOCOL_VERSION`, since the sync device record and the settings path change
   shape; the protocol check already refuses a mismatched client with a message to update. Both
   clients stop sending `x-account-id`.
6. **Web app.** Remove the header, the type fields and the `userId` copy in `episodeMarks.ts`. The
   Household Sources note is reworded by [household-sources.md](household-sources.md), which lands
   first and leaves only `showRecommendations` in account settings.
7. **Flutter app.** Remove `lib/src/auth/` and the account id from session bootstrap, the sync client,
   `SyncDevice` and the local configuration page. Remove `userId` and `accountId` from
   `backup_export.dart`; the importer already drops `userId`.
8. **Docs.** Update ADR-013 (the column no longer remains), the data model and source scoping sections
   of `architecture.md`, the backup format descriptions, and anywhere else "account" means the server.
   Reword comments in `accountSettings.ts` and `sourceScope.ts`.

## Questions to settle

- **What to call the settings.** `settings`, `server_settings` or `household_settings` for the table,
  and whether `/api/account-settings` becomes `/api/settings`. The backup's `settings` block can keep
  its name.
- **Older apps reading newer backups.** A Flutter app from before this change importing a backup
  without `accountId`: check whether anything there reads it before dropping it from exports. If
  something does, keep writing `accountId: 'local'` for a release.
- **The Flutter auth layer.** Nothing sets a token today. Confirm nothing else (the guest connections
  design, say) was planning to reuse it before deleting it.
