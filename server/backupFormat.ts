/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import { readMediaType } from "../src/lib/titleIdentity";
import { SHARED_MESSAGES } from "../src/lib/sharedMessages";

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

// Format 11 is where MyTV went public. Older formats came from test
// installs before then and are refused rather than upgraded.
export const BACKUP_FORMAT_VERSION = 13;

// Backups older than this are refused. Backups without `backupFormat`
// predate format versioning and are treated as too old.
const OLDEST_RESTORABLE_BACKUP_FORMAT = 11;

type Backup = Record<string, unknown>;

// Step N turns a format N-1 backup into format N.
const BACKUP_FORMAT_UPGRADES: Record<number, (backup: Backup) => Backup> = {
  // Format 12 has no account (ADR-013): no `accountId` or `userId` on the
  // backup or its rows, and no account settings (a profile backup's
  // `settings`, a full backup's `accountSettings`). A backup from before
  // profiles chose their source list and Search for Matches has those only
  // as account settings, so they move onto its profiles here, as the schema
  // migration that made them the profile's moved them.
  12: (backup) => {
    const { userId: _userId, accountId: _accountId, settings, accountSettings, ...rest } = backup;
    const result: Backup = { ...rest };
    for (const [key, value] of Object.entries(result)) {
      if (Array.isArray(value)) result[key] = value.map(withoutAccount);
    }
    if (result.profile && typeof result.profile === "object") {
      const legacy = (settings ?? {}) as Backup;
      result.profile = withLegacyProfileSettings(
        withoutAccount(result.profile) as Backup,
        legacy.householdSources === true,
        typeof legacy.enableAI === "boolean" ? legacy.enableAI : undefined,
      );
    }
    if (Array.isArray(result.profiles)) {
      const legacy = (key: string) =>
        Array.isArray(accountSettings)
          ? (accountSettings as Backup[]).find((row) => row?.key === key)?.value
          : undefined;
      const enableAI = legacy("enableAI");
      result.profiles = (result.profiles as unknown[]).map((profile) =>
        profile && typeof profile === "object"
          ? withLegacyProfileSettings(
              profile as Backup,
              legacy("householdSources") === "true",
              enableAI === "false" ? false : undefined,
            )
          : profile,
      );
    }
    return result;
  },
  // Format 13 names a profile's device fields for who it belongs to, not
  // where it was made, since the web app can give it to another device:
  // `originKind`, `originDeviceId` and `originDeviceName` become `ownerKind`,
  // `ownerDeviceId` and `ownerDeviceName`, on profiles and registrations.
  13: (backup) => {
    const result: Backup = { ...backup };
    if (result.profile && typeof result.profile === "object") {
      result.profile = withOwnerFields(result.profile as Backup);
    }
    for (const list of ["profiles", "privateProfiles"]) {
      if (Array.isArray(result[list])) {
        result[list] = (result[list] as unknown[]).map((row) =>
          row && typeof row === "object" ? withOwnerFields(row as Backup) : row,
        );
      }
    }
    return result;
  },
};

function withOwnerFields(row: Backup): Backup {
  const { originKind, originDeviceId, originDeviceName, ...rest } = row;
  return {
    ...rest,
    ...(originKind !== undefined && { ownerKind: originKind }),
    ...(originDeviceId !== undefined && { ownerDeviceId: originDeviceId }),
    ...(originDeviceName !== undefined && { ownerDeviceName: originDeviceName }),
  };
}

function withoutAccount(row: unknown): unknown {
  if (!row || typeof row !== "object" || Array.isArray(row)) return row;
  const { userId: _userId, accountId: _accountId, ...rest } = row as Backup;
  return rest;
}

// The profile's own settings where it has them, otherwise the account's.
function withLegacyProfileSettings(
  profile: Backup,
  householdSources: boolean,
  enableAI: boolean | undefined,
): Backup {
  return {
    ...profile,
    useHouseholdSources: profile.useHouseholdSources ?? (householdSources ? 1 : 0),
    searchForMatches:
      profile.searchForMatches ?? (enableAI === undefined ? null : enableAI ? 1 : 0),
  };
}

// The lists of a backup whose rows are titles, each with a media type.
const TITLE_LISTS = [
  "shows",
  "recommendations",
  "receivedRecommendations",
  "sentRecommendations",
] as const;

// Reads the media type of every title in a current-format backup: TV when
// left out, as everywhere (src/lib/titleIdentity.ts). A backup holding a
// value that is not a media type is refused, rather than a title restored
// as the wrong kind or the restore stopping halfway on the database's
// check.
export function readBackupMediaTypes(backup: Backup): BackupFormatResult {
  const read = (row: unknown) => {
    if (!row || typeof row !== "object") return row;
    const mediaType = readMediaType((row as Backup).mediaType);
    if (!mediaType) throw new Error(SHARED_MESSAGES.backupUnreadableTitle);
    return { ...(row as Backup), mediaType };
  };
  try {
    const result: Backup = { ...backup };
    for (const list of TITLE_LISTS) {
      if (Array.isArray(backup[list])) result[list] = (backup[list] as unknown[]).map(read);
    }
    if (Array.isArray(backup.pendingRecommendations)) {
      result.pendingRecommendations = (backup.pendingRecommendations as Backup[]).map((pending) => {
        if (typeof pending?.shows !== "string") return pending;
        const shows: unknown = JSON.parse(pending.shows);
        return Array.isArray(shows)
          ? { ...pending, shows: JSON.stringify(shows.map(read)) }
          : pending;
      });
    }
    return { ok: true, backup: result };
  } catch (e) {
    return { ok: false, error: e instanceof Error ? e.message : String(e) };
  }
}

export type BackupFormatResult = { ok: true; backup: Backup } | { ok: false; error: string };

// Checks the backup's format and brings it up to the current one.
// Newer backups are refused rather than read by older code, which could
// silently drop or misread what it doesn't know.
export function upgradeBackupFormat(backup: Backup): BackupFormatResult {
  const format = backup.backupFormat;
  if (format === undefined) {
    return {
      ok: false,
      error: SHARED_MESSAGES.backupOlder,
    };
  }
  if (typeof format !== "number" || !Number.isInteger(format) || format < 0) {
    return { ok: false, error: SHARED_MESSAGES.backupFormatUnknown };
  }
  if (format > BACKUP_FORMAT_VERSION) {
    return {
      ok: false,
      error: SHARED_MESSAGES.backupNewer,
    };
  }
  if (format < OLDEST_RESTORABLE_BACKUP_FORMAT) {
    return {
      ok: false,
      error: SHARED_MESSAGES.backupOlder,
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
