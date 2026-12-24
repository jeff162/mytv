// A household's data in every table a full backup holds, for tests that need
// a whole server rather than the few rows one rule turns on: a backup round
// trip, say. Fill an empty database with it and run from there.
//
// It sets every column of those tables in at least one row, and has the
// shapes restores have got wrong: a profile on the household source list and
// one on its own, sources linked "Same as" and "Provided by", a paused source,
// a movie, an archived show, specials being watched, every episode mark state,
// recommenders linked to a friend and named only, a friend whose profile is
// private and uses the household source list, names with non-ASCII capitals, and the household sends and receipts
// between profiles. `fullBackup.test.ts` fails when a new column is left empty
// here, so grow it with the schema.
//
// The rows are written as the server stores them (ids derived where the server
// derives them, flags as 0/1), so a test can compare tables before and after.

import type Database from "better-sqlite3";

import { episodeMarkId } from "../../../src/lib/episodeMarks";
import { recommenderId } from "../../../src/lib/recommenders";
import { HOUSEHOLD_SOURCE_SCOPE_ID } from "../../sourceScope";

export const FULL_DATASET_PROFILES = { household: "profile-pat", ownSources: "profile-elodie" };

const PAT = FULL_DATASET_PROFILES.household;
const ELODIE = FULL_DATASET_PROFILES.ownSources;
const PRIVATE = "private-robin";

type Row = Record<string, string | number | null>;

const TABLES: Record<string, Row[]> = {
  profiles: [
    {
      id: PAT,
      name: "Pat",
      initials: "PA",
      color: "283593",
      ownerKind: "server",
      ownerDeviceId: null,
      ownerDeviceName: null,
      createdAt: 1_700_000_000_000,
      useHouseholdSources: 1,
      householdJoinedAt: 1_700_000_100_000,
      searchForMatches: 1,
    },
    {
      id: ELODIE,
      name: "Élodie",
      initials: "ÉL",
      color: "00695c",
      ownerKind: "device",
      ownerDeviceId: "device-tablet",
      ownerDeviceName: "Tablette",
      createdAt: 1_700_000_200_000,
      useHouseholdSources: 0,
      householdJoinedAt: null,
      searchForMatches: 0,
    },
  ],
  private_profiles: [
    {
      id: PRIVATE,
      name: "Robin",
      initials: "RO",
      color: "ef6c00",
      ownerDeviceName: "Robin's phone",
      takenLocalBy: "device-robin",
      registeredAt: 1_700_000_300_000,
    },
  ],
  private_household_users: [{ privateProfileId: PRIVATE, deviceId: "device-robin" }],
  sources: [
    source("src-netflix", HOUSEHOLD_SOURCE_SCOPE_ID, "Netflix"),
    {
      ...source("src-max", HOUSEHOLD_SOURCE_SCOPE_ID, "Max"),
      isActive: 0,
      suspendedAt: 1_700_100_000_000,
    },
    {
      ...source("src-hbo", HOUSEHOLD_SOURCE_SCOPE_ID, "HBO"),
      networkName: "HBO",
      aliasForSourceId: "src-max",
    },
    {
      ...source("src-amc", HOUSEHOLD_SOURCE_SCOPE_ID, "AMC"),
      type: "ota",
      providedBySourceId: "src-netflix",
      detailsVersion: 3,
      availabilityVersion: 2,
      relationshipVersion: 4,
    },
    source("src-orf", ELODIE, "ÖRF"),
  ],
  shows: [
    {
      ...show("show-severance", PAT, "Severance"),
      service: "Apple TV+",
      tmdbId: 95396,
      currentSeason: 2,
      currentEpisode: 3,
      progressVersion: 5,
      status: "watching",
      lastAcknowledgedEpisode: "S2E4",
      lastWatchedAt: 1_700_500_000_000,
      availableSince: 1_700_400_000_000,
      watchingSpecials: 1,
    },
    {
      ...show("show-elite", PAT, "Élite"),
      service: "Netflix",
      tmdbId: 76669,
      currentSeason: 8,
      currentEpisode: 8,
      status: "completed",
      isArchived: 1,
      rating: 3,
      suggestToOthers: 1,
      comments: "Ça vaut le coup",
      lastWatchedAt: 1_700_600_000_000,
    },
    { ...show("show-arrival", ELODIE, "Arrival"), mediaType: "movie", tmdbId: 329865 },
    { ...show("show-news", ELODIE, "Local News"), service: "ÖRF" },
  ],
  titles: [
    {
      ...title("tv", 95396),
      title: "Severance",
      posterUrl: "https://image.tmdb.org/t/p/w500/severance.jpg",
      nextEpisodeReleaseDate: "2026-12-24",
      lastAiredDate: "2026-12-17",
      totalSeasons: 2,
      totalEpisodes: 19,
      tmdbData: JSON.stringify({
        name: "Severance",
        watch_region: "US",
        seasons: [{ season_number: 0, episode_count: 2 }],
      }),
      watchRegion: "US",
      fetchedAt: 1_700_990_000_000,
    },
    title("tv", 76669),
    title("movie", 329865),
    {
      ...title("tv", 95480),
      posterUrl: "https://image.tmdb.org/t/p/w500/slow-horses.jpg",
      totalSeasons: 4,
      tmdbData: JSON.stringify({ number_of_seasons: 4 }),
    },
  ],
  episode_marks: [
    mark("show-severance", 0, 1, "watched"),
    { ...mark("show-severance", 0, 2, "skipped"), tmdbEpisodeId: 4_000_002 },
    mark("show-severance", 1, 4, "unwatched"),
    mark("show-severance", 1, 5, "cleared"),
  ],
  recommendations: [
    {
      id: "rec-slow-horses",
      profileId: PAT,
      title: "Slow Horses",
      notes: "Start with season 2",
      service: "Apple TV+",
      mediaType: "tv",
      tmdbId: 95480,
      createdAt: 1_700_700_000_000,
      updatedAt: 1_700_700_000_500,
    },
    {
      id: "rec-amelie",
      profileId: ELODIE,
      title: "Amélie",
      notes: null,
      service: null,
      mediaType: "movie",
      tmdbId: null,
      createdAt: 1_700_800_000_000,
      updatedAt: 1_700_800_000_000,
    },
  ],
  contacts: [
    contact("contact-elodie", PAT, "Élodie", ELODIE),
    contact("contact-robin", ELODIE, "Robin", PRIVATE),
    contact("contact-sid", PAT, "Sid", null),
  ],
  recommenders: [
    recommender(PAT, "show", "show-severance", "contact-elodie", "Élodie"),
    recommender(PAT, "show", "show-severance", null, "a coworker"),
    recommender(PAT, "recommendation", "rec-slow-horses", "contact-sid", "Sid"),
    recommender(ELODIE, "recommendation", "rec-amelie", "contact-robin", "Robin"),
  ],
  received_recommendations: [
    {
      id: "received-1",
      profileId: ELODIE,
      mediaType: "tv",
      tmdbId: 76669,
      contactId: "contact-robin",
      receivedAt: 1_700_900_000_000,
      friendProfileId: PRIVATE,
      title: "Élite",
    },
  ],
  sent_recommendations: [
    {
      id: "sent-1",
      profileId: PAT,
      friendProfileId: ELODIE,
      mediaType: "tv",
      tmdbId: 95396,
      title: "Severance",
      sentAt: 1_700_950_000_000,
    },
  ],
  pending_recommendations: [
    {
      id: "pending-1",
      senderProfileId: PRIVATE,
      recipientProfileId: PAT,
      shows: JSON.stringify([
        { title: "Shōgun", mediaType: "tv", service: "Hulu", tmdbId: 126308 },
      ]),
      sentAt: 1_701_000_000_000,
    },
  ],
};

/** Fills [db], which should hold no rows yet, with the dataset. */
export function seedFullDataset(db: Database.Database): void {
  db.transaction(() => {
    for (const [table, rows] of Object.entries(TABLES)) {
      for (const row of rows) {
        const columns = Object.keys(row);
        db.prepare(
          `INSERT INTO ${table} (${columns.join(", ")}) VALUES (${columns.map((c) => `@${c}`).join(", ")})`,
        ).run(row);
      }
    }
  })();
}

function source(id: string, profileId: string, name: string): Row {
  return {
    id,
    profileId,
    name,
    type: "streaming",
    isActive: 1,
    networkName: null,
    aliasForSourceId: null,
    providedBySourceId: null,
    suspendedAt: null,
    detailsVersion: 1,
    availabilityVersion: 1,
    relationshipVersion: 1,
    updatedAt: 1_700_050_000_000,
  };
}

function show(id: string, profileId: string, title: string): Row {
  return {
    id,
    profileId,
    title,
    service: null,
    mediaType: "tv",
    tmdbId: null,
    currentSeason: 1,
    currentEpisode: 0,
    progressVersion: 1,
    status: "want-to-watch",
    isArchived: 0,
    lastAcknowledgedEpisode: null,
    rating: null,
    suggestToOthers: 0,
    comments: null,
    lastWatchedAt: null,
    createdAt: 1_700_300_000_000,
    updatedAt: 1_700_350_000_000,
    availableSince: null,
    watchingSpecials: 0,
  };
}

function title(mediaType: string, tmdbId: number): Row {
  return {
    mediaType,
    tmdbId,
    title: null,
    posterUrl: null,
    nextEpisodeReleaseDate: null,
    lastAiredDate: null,
    totalSeasons: null,
    totalEpisodes: null,
    tmdbData: null,
    watchRegion: null,
    fetchedAt: null,
  };
}

function mark(showId: string, season: number, episode: number, state: string): Row {
  return {
    id: episodeMarkId(showId, season, episode),
    profileId: PAT,
    showId,
    seasonNumber: season,
    episodeNumber: episode,
    state,
    tmdbEpisodeId: null,
    updatedAt: 1_700_550_000_000,
  };
}

function contact(id: string, profileId: string, name: string, friendProfileId: string | null): Row {
  return { id, profileId, name, friendProfileId, updatedAt: 1_700_060_000_000 };
}

function recommender(
  profileId: string,
  parentKind: "show" | "recommendation",
  parentId: string,
  contactId: string | null,
  name: string,
): Row {
  return {
    id: recommenderId(parentKind, parentId, contactId, name),
    profileId,
    parentKind,
    parentId,
    contactId,
    name,
    createdAt: 1_700_650_000_000,
  };
}
