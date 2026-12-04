/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import { matchFriendByName, recommenderId } from "../src/lib/recommenders";
import { convertAcceptNotes, splitRecommenderNames } from "../src/lib/recommenderConversion";
import { convertedStatus } from "../src/lib/showStatus";
import type { Show } from "../src/lib/types";
import { getCaughtUpRecord, hasAiredSeasonData } from "../src/lib/utils";
import { readMediaType } from "../src/lib/titleIdentity";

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
// 5: who recommended a show or recommendation is one list of rows
// (`recommenders`, src/lib/recommenders.ts) instead of two link tables
// (`showRecommenders`, `recommendationRecommenders`), converted as
// migration 33 converts the database. Only a full backup had the link
// tables, so an older profile backup is unchanged.
// 6: recommenders kept as text (a recommendation's `recommender`, and the
// "Recommended by" line Accept wrote into a show's `comments`) become
// recommender rows, converted as migration 34 converts the database.
// 7: titles carry a media type (`mediaType`, tv or movie; see
// src/lib/titleIdentity.ts). An older backup holds only TV and reads as it
// is. The bump keeps an older MyTV from restoring movies as TV shows.
// 8: a show's status is what its user decided, with want-to-watch, and caught
// up is worked out (src/lib/showStatus.ts), converted as migration 37 converts
// the database.
// 9: marks on single episodes (`episodeMarks`, src/lib/episodeMarks.ts). An
// older backup has none and reads as it is. The bump keeps an older MyTV from
// restoring a show without them, which would call skipped episodes watched.
// 10: a show's startedAt, which decided the specials that counted. Nothing
// reads it since format 11's rule, and a restore leaves it out.
// 11: a caught-up show sets its unwatched specials aside by recording the
// newest thing that has aired in `lastAcknowledgedEpisode`
// (getCaughtUpRecord in src/lib/utils.ts). A show an older backup has with
// no regular episode left records it on the way in, as migration 41 does.
export const BACKUP_FORMAT_VERSION = 11;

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
  // A link that names one of the backup's shows or recommendations and a
  // friend of the same profile becomes a row with the friend's name; the
  // rest are dropped. The id rule is copied, as migration 33 copies it.
  5: (backup) => {
    const { showRecommenders, recommendationRecommenders, ...rest } = backup;
    if (showRecommenders === undefined && recommendationRecommenders === undefined) {
      return backup;
    }
    const rows = (value: unknown) => (Array.isArray(value) ? (value as Backup[]) : []);
    const contacts = rows(backup.contacts);
    const recommenders: Backup[] = [];
    const convert = (
      parentKind: "show" | "recommendation",
      links: unknown,
      parents: Backup[],
      parentKey: string,
    ) => {
      for (const link of rows(links)) {
        const parent = parents.find((row) => row.id === link[parentKey]);
        const contact = contacts.find(
          (row) => row.id === link.contactId && row.profileId === parent?.profileId,
        );
        if (!parent || !contact || typeof parent.profileId !== "string") continue;
        const id = `${parentKind}:${parent.id}:contact:${contact.id}`;
        if (recommenders.some((row) => row.id === id)) continue;
        recommenders.push({
          id,
          userId: parent.userId ?? "local",
          profileId: parent.profileId,
          parentKind,
          parentId: parent.id,
          contactId: contact.id,
          name: contact.name,
          createdAt: typeof backup.exportedAt === "number" ? backup.exportedAt : Date.now(),
        });
      }
    };
    convert("show", showRecommenders, rows(backup.shows), "showId");
    convert(
      "recommendation",
      recommendationRecommenders,
      rows(backup.recommendations),
      "recommendationId",
    );
    return { ...rest, recommenders };
  },
  // A name links to a friend in the backup when exactly one friend of the
  // same profile has it; a shows-only backup has no friends, so its names
  // stay text.
  6: (backup) => {
    const rows = (value: unknown) => (Array.isArray(value) ? (value as Backup[]) : []);
    const contacts = rows(backup.contacts).filter(
      (row): row is Backup & { id: string; name: string } =>
        typeof row.id === "string" && typeof row.name === "string",
    );
    const recommenders = [...rows(backup.recommenders)];
    const add = (parentKind: "show" | "recommendation", parent: Backup, names: string[]) => {
      if (typeof parent.id !== "string") return;
      for (const name of names) {
        const friend = matchFriendByName(
          name,
          contacts.filter((contact) => contact.profileId === parent.profileId),
        );
        const id = recommenderId(parentKind, parent.id, friend?.id ?? null, friend?.name ?? name);
        if (recommenders.some((row) => row.id === id)) continue;
        recommenders.push({
          id,
          userId: parent.userId ?? "local",
          profileId: parent.profileId ?? null,
          parentKind,
          parentId: parent.id,
          contactId: friend?.id ?? null,
          name: friend?.name ?? name,
          createdAt:
            typeof parent.createdAt === "number"
              ? parent.createdAt
              : typeof backup.exportedAt === "number"
                ? backup.exportedAt
                : Date.now(),
        });
      }
    };
    const recommendations = rows(backup.recommendations).map(({ recommender, ...rec }) => {
      add(
        "recommendation",
        rec,
        splitRecommenderNames(typeof recommender === "string" ? recommender : null),
      );
      return rec;
    });
    const shows = rows(backup.shows).map((show) => {
      if (typeof show.comments !== "string") return show;
      const converted = convertAcceptNotes(show.comments);
      if (converted.names.length === 0) return show;
      add("show", show, converted.names);
      return { ...show, comments: converted.comments };
    });
    return {
      ...backup,
      ...(Array.isArray(backup.shows) ? { shows } : {}),
      ...(Array.isArray(backup.recommendations) ? { recommendations } : {}),
      recommenders,
    };
  },
  // Every title in an older backup is TV, and a title without a media type
  // reads as TV (`readBackupMediaTypes`), so nothing changes.
  7: (backup) => backup,
  8: (backup) => {
    if (!Array.isArray(backup.shows)) return backup;
    const shows = (backup.shows as Array<Backup & Show>).map((show) => ({
      ...show,
      status: convertedStatus({
        ...show,
        isArchived: !!show.isArchived,
        isMovie: show.mediaType === "movie",
        hasAired: hasAiredSeasonData(show),
      }),
    }));
    return { ...backup, shows };
  },
  9: (backup) => backup,
  10: (backup) => backup,
  11: (backup) => {
    if (!Array.isArray(backup.shows)) return backup;
    const marks = Array.isArray(backup.episodeMarks) ? (backup.episodeMarks as Backup[]) : [];
    const shows = (backup.shows as Backup[]).map((show) => {
      if (show.mediaType === "movie" || !show.tmdbData) return show;
      const acknowledged = getCaughtUpRecord({
        ...show,
        marks: marks.filter((mark) => mark.showId === show.id),
      } as unknown as Show);
      return acknowledged === undefined ? show : { ...show, lastAcknowledgedEpisode: acknowledged };
    });
    return { ...backup, shows };
  },
};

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
    if (!mediaType) throw new Error("This backup holds a title MyTV can't read.");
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
