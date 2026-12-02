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
// - No position covers season 0 (specials), so a special's mark alone says
//   its state; which specials count is in utils.ts.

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
export type EpisodeMarkLike = Pick<EpisodeMark, "seasonNumber" | "episodeNumber" | "state"> &
  Partial<Pick<EpisodeMark, "tmdbEpisodeId" | "updatedAt">>;

/** An edit of a mark, dated when it is made. */
export type EpisodeMarkEdit = Omit<EpisodeMark, "id" | "profileId" | "showId">;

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

/** A special's state too, which no position decides, for Update Progress. */
export function shownEpisodeState(
  show: Position,
  season: number,
  episode: number,
): Exclude<EpisodeMarkState, "cleared"> {
  const mark = findMark(show.marks, season, episode);
  if (mark && mark.state !== "cleared") return mark.state;
  return season > 0 && !isPastPosition(show, season, episode) ? "watched" : "unwatched";
}

// --- Choices ---
// What the user can say about a show's episodes, and what each does to the
// position and the marks.
// - up-to: watched up to here. The position moves here, and no `unwatched`
//   mark it covers stands. Moving back also clears the `watched` marks after
//   it, since the user is watching those again. Skips stay, except on the
//   episode chosen.
// - caught-up: the same to the latest aired episode, which the user did not
//   choose, so a skip on it stays too.
// - watched, skip, not-watched: this episode alone. The position stays.
//
// Update Progress collects choices and applies them on Save (`addChoice`), so
// a position the user passed through on the way has no effect.

export interface EpisodeChoice {
  kind: "up-to" | "caught-up" | "watched" | "skip" | "not-watched";
  season: number;
  episode: number;
  tmdbEpisodeId?: number | null;
}

const movesPosition = ({ kind }: EpisodeChoice) => kind === "up-to" || kind === "caught-up";

/** Adds a choice to those made, where only the last position counts. */
export function addChoice(choices: EpisodeChoice[], choice: EpisodeChoice): EpisodeChoice[] {
  return [
    ...(movesPosition(choice) ? choices.filter((made) => !movesPosition(made)) : choices),
    choice,
  ];
}

export interface ProgressState {
  currentSeason: number;
  currentEpisode: number;
  marks: EpisodeMarkLike[];
}

export function applyChoices(show: Position, choices: EpisodeChoice[]): ProgressState {
  return choices.reduce(applyChoice, {
    currentSeason: show.currentSeason,
    currentEpisode: show.currentEpisode,
    marks: show.marks ?? [],
  });
}

function applyChoice(show: ProgressState, choice: EpisodeChoice): ProgressState {
  const { season, episode } = choice;
  if (movesPosition(choice)) {
    const moved = { currentSeason: season, currentEpisode: episode };
    const back = isPastPosition(moved, show.currentSeason, show.currentEpisode);
    const marks = show.marks.map((mark) => {
      if (mark.seasonNumber < 1) return mark;
      const after = isPastPosition(moved, mark.seasonNumber, mark.episodeNumber);
      const chosen =
        choice.kind === "up-to" && mark.seasonNumber === season && mark.episodeNumber === episode;
      const clear =
        chosen ||
        (!after && mark.state === "unwatched") ||
        (after && back && mark.state === "watched");
      return clear ? { ...mark, state: "cleared" as const } : mark;
    });
    return { ...moved, marks };
  }
  if (choice.kind === "watched") return withMark(show, choice, "watched");
  if (choice.kind === "skip") return withMark(show, choice, "skipped");
  // An `unwatched` mark past the position would still stand once it moved on.
  const unwatchedAnyway = season < 1 || isPastPosition(show, season, episode);
  return withMark(show, choice, unwatchedAnyway ? "cleared" : "unwatched");
}

function withMark(
  show: ProgressState,
  { season, episode, tmdbEpisodeId }: EpisodeChoice,
  state: EpisodeMarkState,
): ProgressState {
  const existing = findMark(show.marks, season, episode);
  if (!existing && state === "cleared") return show;
  const mark: EpisodeMarkLike = {
    ...existing,
    seasonNumber: season,
    episodeNumber: episode,
    state,
    tmdbEpisodeId: tmdbEpisodeId ?? existing?.tmdbEpisodeId ?? null,
  };
  return { ...show, marks: [...show.marks.filter((m) => m !== existing), mark] };
}

/** The marks of `after` that differ from `before`, to be written. */
export function changedMarks(
  before: EpisodeMarkLike[] | undefined,
  after: EpisodeMarkLike[],
): EpisodeMarkLike[] {
  return after.filter(
    (mark) =>
      (findMark(before, mark.seasonNumber, mark.episodeNumber)?.state ?? "cleared") !== mark.state,
  );
}

/** What puts the episodes of `changes` back to how `before` had them. */
export function restoredMarks(
  before: EpisodeMarkLike[] | undefined,
  changes: EpisodeMarkLike[],
): EpisodeMarkLike[] {
  return changes.map((change) => ({
    ...change,
    state: findMark(before, change.seasonNumber, change.episodeNumber)?.state ?? "cleared",
  }));
}

/**
 * Dates edits made now. Each is after the edit it replaces, because the clock
 * can step back and the newest edit wins.
 */
export function datedMarks(
  stored: EpisodeMarkLike[] | undefined,
  changes: EpisodeMarkLike[],
  now = Date.now(),
): EpisodeMarkEdit[] {
  return changes.map(({ seasonNumber, episodeNumber, state, tmdbEpisodeId }) => ({
    seasonNumber,
    episodeNumber,
    state,
    tmdbEpisodeId: tmdbEpisodeId ?? null,
    updatedAt: Math.max(now, (findMark(stored, seasonNumber, episodeNumber)?.updatedAt ?? -1) + 1),
  }));
}

/** A show's marks with edits of them stored. */
export function withMarks(
  marks: EpisodeMarkLike[] | undefined,
  edits: EpisodeMarkEdit[],
): EpisodeMarkLike[] {
  return [
    ...(marks ?? []).filter((mark) => !findMark(edits, mark.seasonNumber, mark.episodeNumber)),
    ...edits,
  ];
}

function findMark<T extends EpisodeMarkLike>(
  marks: T[] | undefined,
  season: number,
  episode: number,
): T | undefined {
  return marks?.find((m) => m.seasonNumber === season && m.episodeNumber === episode);
}

// --- Season 0 positions ---
// A position is never in season 0, whose episodes have marks. One from before
// that (an old page, its offline queue, an older device or a backup) says the
// specials up to it were watched, and nothing about the seasons. Flutter's
// `specialsWatched` is the same. Migration 39 has its own copy.

// More specials than any show has, so a wrong number cannot write without end.
const MOST_SPECIALS = 1000;

/** The marks a season 0 position stands for, or null for any other position. */
export function specialsWatched(
  season: unknown,
  episode: unknown,
  updatedAt: number,
): EpisodeMarkEdit[] | null {
  if (typeof season !== "number" || season >= 1) return null;
  const count = typeof episode === "number" ? Math.min(Math.floor(episode), MOST_SPECIALS) : 0;
  return Array.from({ length: Math.max(0, count) }, (_, index) => ({
    seasonNumber: 0,
    episodeNumber: index + 1,
    state: "watched" as const,
    tmdbEpisodeId: null,
    updatedAt,
  }));
}

/** A backup with its season 0 positions converted. A mark it has wins. */
export function withoutSeasonZeroPositions<T extends Record<string, unknown>>(backup: T): T {
  if (!Array.isArray(backup.shows)) return backup;
  const marks: unknown[] = Array.isArray(backup.episodeMarks) ? [...backup.episodeMarks] : [];
  const idOf = (mark: any) => episodeMarkId(mark?.showId, mark?.seasonNumber, mark?.episodeNumber);
  const known = new Set(marks.map(idOf));
  let found = false;
  const shows = backup.shows.map((show: any) => {
    const updatedAt = typeof show?.updatedAt === "number" ? show.updatedAt : 0;
    const watched = specialsWatched(show?.currentSeason, show?.currentEpisode, updatedAt);
    if (!watched) return show;
    found = true;
    for (const edit of watched) {
      const mark = { ...edit, showId: show.id, profileId: show.profileId, userId: show.userId };
      if (!known.has(idOf(mark))) marks.push(mark);
    }
    return { ...show, currentSeason: 1, currentEpisode: 0 };
  });
  return found ? { ...backup, shows, episodeMarks: marks } : backup;
}
