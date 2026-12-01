/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// --- Episode marks ---
// The exceptions to a show's position, which says every regular episode up to
// it was watched and none after it (see _Episode marks_ in
// docs/architecture.md). Synced as the `episode_mark` entity. Flutter's
// `episode_marks.dart` is the same.
// - A mark is watched, skipped, unwatched or cleared. Skipped is neither
//   watched nor remaining.
// - Cleared is no mark: the position decides again. It is stored so that a
//   mark is only ever set, never deleted, and the newest edit of each wins.
//   Storing the state the position gave instead would go wrong once it moved.
// - A mark's id is derived from its episode, so two devices marking one
//   episode make one row.
// - Season 0 (specials) has marks, which the rules here do not read yet: they
//   count once specials do.

export type EpisodeMarkState = "watched" | "skipped" | "unwatched" | "cleared";

export interface EpisodeMark {
  id: string;
  profileId: string;
  showId: string;
  seasonNumber: number;
  episodeNumber: number;
  state: EpisodeMarkState;
  /** Kept from the start: it cannot be recovered once TMDB renumbers. */
  tmdbEpisodeId: number | null;
  updatedAt: number;
}

/** What the rules read. */
export type EpisodeMarkLike = Pick<EpisodeMark, "seasonNumber" | "episodeNumber" | "state">;

export function isEpisodeMarkState(value: unknown): value is EpisodeMarkState {
  return value === "watched" || value === "skipped" || value === "unwatched" || value === "cleared";
}

export function episodeMarkId(showId: string, season: number, episode: number): string {
  return `${showId}:${season}:${episode}`;
}

// A mark from sync or a backup, or null when it names no episode or state.
export function readEpisodeMark(row: unknown): Omit<EpisodeMark, "id" | "profileId"> | null {
  if (!row || typeof row !== "object") return null;
  const { showId, seasonNumber, episodeNumber, state, tmdbEpisodeId, updatedAt } = row as Record<
    string,
    unknown
  >;
  const whole = (value: unknown, least: number): value is number =>
    typeof value === "number" && Number.isSafeInteger(value) && value >= least;
  if (typeof showId !== "string" || !showId || !isEpisodeMarkState(state)) return null;
  if (!whole(seasonNumber, 0) || !whole(episodeNumber, 1) || !whole(updatedAt, 0)) return null;
  return {
    showId,
    seasonNumber,
    episodeNumber,
    state,
    tmdbEpisodeId: whole(tmdbEpisodeId, 1) ? tmdbEpisodeId : null,
    updatedAt,
  };
}

interface Position {
  currentSeason: number;
  currentEpisode: number;
  marks?: EpisodeMarkLike[];
}

export function isPastPosition(show: Position, season: number, episode: number): boolean {
  return (
    season > show.currentSeason ||
    (season === show.currentSeason && episode > (show.currentEpisode ?? 0))
  );
}

/** The marks on regular episodes that say something. */
export function regularMarks(show: Position): EpisodeMarkLike[] {
  return (show.marks ?? []).filter((mark) => mark.seasonNumber > 0 && mark.state !== "cleared");
}

export function episodeState(show: Position, season: number, episode: number): EpisodeMarkState {
  const mark = regularMarks(show).find(
    (m) => m.seasonNumber === season && m.episodeNumber === episode,
  );
  if (mark) return mark.state;
  return isPastPosition(show, season, episode) ? "unwatched" : "watched";
}
