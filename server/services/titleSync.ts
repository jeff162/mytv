/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Titles between the server and a device, apart from the operation log: they
// are TMDB's data, not edits (ADR-027). Flutter's side is
// `sync/title_sync.dart`.
//
// - `GET /api/sync/titles` lists the profile's titles with the age of each
//   copy here. The device compares them with its own, then sends those it
//   holds newer and asks for those the server does
//   (`POST /api/sync/titles`), by the rule both share
//   (server/titleFreshness.ts).
// - Only titles the profile has on the server are listed, taken or given, so
//   a device never learns what another profile watches, and a title that
//   only a profile kept on the device has is never asked about.
// - A title sent here changes it for the whole household, so what a device
//   sends is checked (`readSentTitle`), and a fetch dated ahead of this
//   server's clock counts as now, or no later fetch could replace it. The
//   device is told the time that was stored, and keeps that too.

import { db } from "../db";
import { readPosterUrl, tmdbImageExtension } from "../../src/lib/posterUrl";
import { readMediaType, type MediaType } from "../../src/lib/titleIdentity";
import { isNewerCopy, type TitleHolder } from "../titleFreshness";
import type { TitleDetails } from "../titleDetails";
import { isEpochMs } from "../timestamps";
import { listProfileTitles, updatePoster, usedTitle, type ListedTitle } from "../titles";
import { storeFetchedDetails } from "./fetchedTitles";
import { tmdbApiKey, tmdbWatchRegion } from "./tmdb";

/** This server, as a keeper of titles. */
export function serverTitleHolder(): TitleHolder {
  return { watchRegion: tmdbWatchRegion(), asksTmdb: Boolean(tmdbApiKey()) };
}

const keyOf = (title: { mediaType: MediaType; tmdbId: number }) =>
  `${title.mediaType}:${title.tmdbId}`;

export interface TitleExchange {
  /** When each title taken was fetched, as stored here. */
  stored: Array<{ mediaType: MediaType; tmdbId: number; fetchedAt: number | null }>;
  titles: Array<{
    mediaType: MediaType;
    tmdbId: number;
    fetchedAt: number | null;
    posterUrl: string | null;
    tmdbData: string | null;
  }>;
}

/** Takes the titles in [send] that are newer than those here, and gives those in [want]. */
export function exchangeTitles(profileId: string, send: unknown, want: unknown): TitleExchange {
  const held = new Map(listProfileTitles(profileId).map((title) => [keyOf(title), title]));
  const stored: TitleExchange["stored"] = [];
  for (const value of Array.isArray(send) ? send : []) {
    const sent = readSentTitle(value);
    const here = sent && held.get(keyOf(sent));
    if (!sent || !here) continue;
    // One that fails must not stop the rest, or this device would never sync
    // its titles again.
    try {
      if (takeTitle(sent, here)) {
        const { mediaType, tmdbId, fetchedAt } = sent;
        stored.push({ mediaType, tmdbId, fetchedAt });
      }
    } catch (error) {
      console.error(`[sync] Could not store title ${keyOf(sent)}:`, error);
    }
  }

  const titles: TitleExchange["titles"] = [];
  for (const value of Array.isArray(want) ? want : []) {
    const key = readTitleKey(value);
    if (!key || !held.has(keyOf(key))) continue;
    const row = usedTitle(key.mediaType, key.tmdbId);
    if (!row) continue;
    const { mediaType, tmdbId, fetchedAt, posterUrl, tmdbData } = row;
    titles.push({ mediaType, tmdbId, fetchedAt, posterUrl, tmdbData });
  }
  return { stored, titles };
}

interface SentTitle {
  mediaType: MediaType;
  tmdbId: number;
  fetchedAt: number | null;
  posterUrl: string | null;
  details: TitleDetails | null;
}

function takeTitle(sent: SentTitle, held: ListedTitle): boolean {
  const offered = {
    hasDetails: sent.details !== null,
    hasPoster: sent.posterUrl !== null,
    watchRegion: sent.details?.watch_region ?? null,
    fetchedAt: sent.fetchedAt,
  };
  if (!isNewerCopy(offered, held, serverTitleHolder())) return false;
  if (sent.details) {
    storeFetchedDetails(sent.mediaType, sent.tmdbId, sent.details, sent.fetchedAt);
  } else if (sent.posterUrl) {
    updatePoster(sent.mediaType, sent.tmdbId, sent.posterUrl);
  }
  return true;
}

function readTitleKey(value: unknown): { mediaType: MediaType; tmdbId: number } | null {
  const { mediaType: rawMediaType, tmdbId } = isObject(value) ? value : {};
  const mediaType = rawMediaType == null ? null : readMediaType(rawMediaType);
  if (!mediaType || typeof tmdbId !== "number" || !Number.isSafeInteger(tmdbId) || tmdbId <= 0) {
    return null;
  }
  return { mediaType, tmdbId };
}

/** A title as a device sends it, or null when it is not one. */
function readSentTitle(value: unknown): SentTitle | null {
  const key = readTitleKey(value);
  if (!key) return null;
  const { fetchedAt, posterUrl, tmdbData } = value as Record<string, unknown>;
  if (fetchedAt != null && !isEpochMs(fetchedAt)) return null;
  if (tmdbData != null && !areDetailsOf(key, tmdbData)) return null;
  return {
    ...key,
    fetchedAt: fetchedAt == null ? null : Math.min(fetchedAt as number, Date.now()),
    posterUrl: proxiedPoster(posterUrl),
    details: (tmdbData as TitleDetails | null | undefined) ?? null,
  };
}

/**
 * Whether [details] are the title's, in the shape the readers of every
 * profile rely on. Anything else in them is TMDB's own and left as it is.
 */
function areDetailsOf(
  { mediaType, tmdbId }: { mediaType: MediaType; tmdbId: number },
  details: unknown,
): details is TitleDetails {
  if (!isObject(details) || details.id !== tmdbId) return false;
  const name = mediaType === "tv" ? details.name : details.title;
  return (
    typeof name === "string" &&
    optional(details.watch_region, (region) => typeof region === "string") &&
    optional(details.watch_providers, isObject) &&
    optional(details.last_episode_to_air, isObject) &&
    optional(details.next_episode_to_air, isObject) &&
    optional(details.networks, (networks) => isListOf(networks, isObject)) &&
    optional(details.poster_path, (path) => typeof path === "string") &&
    optional(details.seasons, (seasons) =>
      isListOf(
        seasons,
        (season) =>
          isObject(season) &&
          Number.isInteger(season.season_number) &&
          optional(season.episodes, (episodes) => isListOf(episodes, isObject)),
      ),
    )
  );
}

/** A poster address MyTV loads, through this server's image proxy as it stores them. */
function proxiedPoster(value: unknown): string | null {
  const posterUrl = readPosterUrl(value);
  return posterUrl && tmdbImageExtension(posterUrl)
    ? `/api/image-proxy?url=${encodeURIComponent(posterUrl)}`
    : posterUrl;
}

function isObject(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function isListOf(value: unknown, isItem: (item: unknown) => boolean): boolean {
  return Array.isArray(value) && value.every(isItem);
}

function optional(value: unknown, isValid: (value: unknown) => boolean): boolean {
  return value == null || isValid(value);
}
