/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Backups carry their own format version, separate from the database
// schema version. A backup is a document that import reads field by
// field, and most schema changes leave its shape alone. A separate
// number also means the same thing to every client, while each client's
// database has its own schema numbering.
//
// Bump BACKUP_FORMAT_VERSION only when an export changes in a way import
// can't read as-is: a field renamed, a field older imports require
// removed, a value whose meaning or units change, or data restructured.
// Adding or dropping an optional field doesn't need a bump, because import
// already tolerates missing fields and ignores ones it doesn't know. With a
// bump, add a step to BACKUP_FORMAT_UPGRADES so older backups still
// restore, or raise OLDEST_RESTORABLE_BACKUP_FORMAT to stop accepting
// them.

// 2: household sends (`pendingRecommendations`) lost their status. Every
// one is a waiting send, so a format 1 backup would bring back sends
// already accepted or declined. Format 1 is refused rather than upgraded,
// because nothing before the first release needs restoring.
// 3: household sends carry their shows (`shows`) instead of the sender's
// show ids (`recommendationIds`). Upgraded from the backup's own shows.
// Only a full backup has sends, so a profile backup is unchanged.
// 4: show ratings are out of 3 instead of 5 (src/lib/showRating.ts),
// mapped as migration 32 maps the database.
export const BACKUP_FORMAT_VERSION = 4;

// Backups older than this are refused. Backups without `backupFormat`
// predate format versioning and are treated as too old.
const OLDEST_RESTORABLE_BACKUP_FORMAT = 2;

type Backup = Record<string, unknown>;

// Step N turns a format N-1 backup into format N.
const BACKUP_FORMAT_UPGRADES: Record<number, (backup: Backup) => Backup> = {
  // A send keeps the shows its ids name among the backup's shows, as
  // migration 31 does for the database, and one left with none is dropped.
  3: (backup) => {
    if (!Array.isArray(backup.pendingRecommendations)) return backup;
    const shows = Array.isArray(backup.shows) ? (backup.shows as Backup[]) : [];
    const pendingRecommendations = (backup.pendingRecommendations as Backup[])
      .map(({ recommendationIds, ...pending }) => {
        const ids: unknown =
          typeof recommendationIds === "string" ? JSON.parse(recommendationIds) : [];
        const sent = (Array.isArray(ids) ? ids : []).flatMap((id) => {
          const show = shows.find(
            (row) => row.id === id && row.profileId === pending.senderProfileId,
          );
          if (!show) return [];
          return [
            {
              title: show.title,
              service: show.service ?? null,
              tmdbId: show.tmdbId ?? null,
              posterUrl: show.posterUrl ?? null,
            },
          ];
        });
        return { ...pending, shows: JSON.stringify(sent) };
      })
      .filter((pending) => pending.shows !== "[]");
    return { ...backup, pendingRecommendations };
  },
  4: (backup) => {
    if (!Array.isArray(backup.shows)) return backup;
    const toThreePoint = (rating: unknown): unknown => {
      if (typeof rating !== "number" || !Number.isFinite(rating)) return rating ?? null;
      if (rating >= 4) return 3;
      if (rating >= 3) return 2;
      if (rating >= 1) return 1;
      return rating === 0 ? 0 : null;
    };
    const shows = (backup.shows as Backup[]).map((show) =>
      show.rating === undefined ? show : { ...show, rating: toThreePoint(show.rating) },
    );
    return { ...backup, shows };
  },
};

export type BackupFormatResult = { ok: true; backup: Backup } | { ok: false; error: string };

// Checks the backup's format and brings it up to the current one.
// Newer backups are refused rather than read by older code, which could
// silently drop or misread what it doesn't know.
export function upgradeBackupFormat(backup: Backup): BackupFormatResult {
  const format = backup.backupFormat;
  if (format === undefined) {
    return {
      ok: false,
      error: "This backup is from an older version of MyTV and can't be restored.",
    };
  }
  if (typeof format !== "number" || !Number.isInteger(format) || format < 0) {
    return { ok: false, error: "This backup's format isn't recognized." };
  }
  if (format > BACKUP_FORMAT_VERSION) {
    return {
      ok: false,
      error: "This backup was made by a newer version of MyTV. Update MyTV to restore it.",
    };
  }
  if (format < OLDEST_RESTORABLE_BACKUP_FORMAT) {
    return {
      ok: false,
      error: "This backup is from an older version of MyTV and can't be restored.",
    };
  }

  // A step throws when it meets data it can't convert, so the import
  // stops before writing anything.
  let upgraded = backup;
  try {
    for (let next = format + 1; next <= BACKUP_FORMAT_VERSION; next++) {
      upgraded = { ...BACKUP_FORMAT_UPGRADES[next](upgraded), backupFormat: next };
    }
  } catch (e) {
    return { ok: false, error: e instanceof Error ? e.message : String(e) };
  }
  return { ok: true, backup: upgraded };
}
